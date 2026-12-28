package gateway

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log"
	"log/slog"
	"net"
	"net/http"
	"os"
	"time"

	"golang.org/x/net/netutil"
	"golang.org/x/time/rate"

	"delight/imagegateway/internal/origin"
	"delight/imagegateway/internal/spent"
	"delight/imagegateway/internal/wire"
)

const (
	// exchangeTimeout covers a slow fetch, the pacing grid and sending 4 MB. The reader gives up at 30 seconds.
	exchangeTimeout = 30 * time.Second
	drainTimeout    = 20 * time.Second
	housekeeping    = 30 * time.Second
)

// Init creates the claim store that a configuration names.
func Init(path string) error {
	file, err := readFile(path)
	if err != nil {
		return err
	}
	if err := spent.Create(file.Store, time.Now()); err != nil {
		return fmt.Errorf("create the claim store: %w", err)
	}
	return nil
}

// NewKey creates a private key bound to the configuration's claim store.
func NewKey(path, output string, id byte) error {
	file, err := readFile(path)
	if err != nil {
		return err
	}
	store, err := openStore(file.Store, spent.Limits{})
	if err != nil {
		return err
	}
	defer store.Close()
	return writeKey(output, store.ID(), id, time.Now())
}

// ExportKey returns the public file for the Mac preview, if the preview can load it and the configured claim
// store matches the keys. The same key and address always give the same bytes.
func ExportKey(path, relay string) ([]byte, error) {
	if err := checkRelay(relay); err != nil {
		return nil, err
	}
	file, err := readFile(path)
	if err != nil {
		return nil, err
	}
	loaded := config{storePath: file.Store}
	if loaded.keys, loaded.storeID, err = readKeys(file.Keys); err != nil {
		return nil, err
	}
	store, err := loaded.openStore()
	if err != nil {
		return nil, err
	}
	defer store.Close()
	return Export{Relay: relay, KeyConfiguration: loaded.keys[0].Configuration()}.encoded()
}

// SetPaused stops or restarts every copy that shares the configuration's claim store.
func SetPaused(ctx context.Context, path string, paused bool) error {
	file, err := readFile(path)
	if err != nil {
		return err
	}
	store, err := openStore(file.Store, spent.Limits{})
	if err != nil {
		return err
	}
	defer store.Close()
	if err := store.SetPaused(ctx, paused); err != nil {
		return fmt.Errorf("change the claim store: %w", err)
	}
	return nil
}

// Check validates a configuration and everything it names, then describes the store in one line.
func Check(ctx context.Context, path string) (string, error) {
	loaded, err := load(path)
	if err != nil {
		return "", err
	}
	store, err := loaded.openStore()
	if err != nil {
		return "", err
	}
	defer store.Close()
	now := time.Now()
	status, err := store.Status(ctx, now)
	if err != nil {
		return "", fmt.Errorf("read the claim store: %w", err)
	}
	leaf := loaded.certificate.Leaf
	if ahead := status.Clock.Sub(now); ahead > time.Minute {
		return "", fmt.Errorf("the store has seen a time %s ahead of this host's clock", ahead.Round(time.Second))
	}
	if now.Before(leaf.NotBefore) || now.After(leaf.NotAfter) {
		return "", fmt.Errorf("the server certificate is valid from %s to %s", leaf.NotBefore, leaf.NotAfter)
	}
	state := "running"
	if status.Paused {
		state = "paused"
	}
	return fmt.Sprintf(
		"ok: %s, %d of %d claims held, %d of %d requests used today, certificate ends %s",
		state, status.Claims, loaded.limits.Claims, status.Accepted, loaded.limits.Daily,
		leaf.NotAfter.UTC().Format(time.DateOnly)), nil
}

func openStore(path string, limits spent.Limits) (*spent.Store, error) {
	file, err := os.OpenFile(path, os.O_RDONLY, 0)
	if err != nil {
		return nil, fmt.Errorf("open the claim store: %w", reason(err))
	}
	if err := errors.Join(checkPrivate(file), reason(file.Close())); err != nil {
		return nil, fmt.Errorf("open the claim store: %w", err)
	}
	store, err := spent.Open(path, limits)
	if err != nil {
		return nil, fmt.Errorf("open the claim store: %w", err)
	}
	return store, nil
}

func (c config) openStore() (*spent.Store, error) {
	store, err := openStore(c.storePath, c.limits.store())
	if err != nil {
		return nil, err
	}
	if store.ID() != c.storeID {
		return nil, errors.Join(
			errors.New("the private keys belong to another claim store, so make new ones with keygen"), store.Close())
	}
	return store, nil
}

func (c config) serverTLS() *tls.Config {
	return &tls.Config{
		MinVersion:             tls.VersionTLS13,
		Certificates:           []tls.Certificate{c.certificate},
		ClientAuth:             tls.RequireAndVerifyClientCert,
		ClientCAs:              c.clients,
		SessionTicketsDisabled: true, // Every connection proves its identity again.
		VerifyConnection:       c.verifyRelay,
	}
}

var errNotRelay = errors.New("the client isn't the configured relay")

// verifyRelay runs after chain and expiry checks. The authority may serve other clients, so the key must match too.
func (c config) verifyRelay(state tls.ConnectionState) error {
	if len(state.VerifiedChains) == 0 || len(state.PeerCertificates) == 0 {
		return errNotRelay
	}
	if !c.pins[KeyDigest(state.PeerCertificates[0])] {
		return errNotRelay
	}
	return nil
}

// KeyDigest hashes a certificate's public key. Renewing a certificate with the same key keeps it.
func KeyDigest(certificate *x509.Certificate) [sha256.Size]byte {
	return sha256.Sum256(certificate.RawSubjectPublicKeyInfo)
}

// Serve runs until ctx ends, then finishes the requests in progress.
func Serve(ctx context.Context, path string, logs io.Writer) error {
	loaded, err := load(path)
	if err != nil {
		return err
	}
	store, err := loaded.openStore()
	if err != nil {
		return err
	}
	defer store.Close()
	listener, err := (&net.ListenConfig{}).Listen(ctx, "tcp", loaded.listen)
	if err != nil {
		return at("listen", reason(err))
	}
	logger := slog.New(slog.NewJSONHandler(logs, nil))
	return loaded.serve(ctx, listener, store, logger)
}

func (c config) serve(ctx context.Context, listener net.Listener, store *spent.Store, logger *slog.Logger) error {
	opener, err := wire.NewOpener(c.keys)
	if err != nil {
		return errors.Join(err, listener.Close())
	}
	tally := newTally(logger, time.Now())
	server := &http.Server{
		Handler: &handler{
			path: c.path, opener: opener, claims: store, now: time.Now, tally: tally,
			fetcher:  origin.NewFetcher(c.origins, c.limits.Fetches, c.limits.HostFetches),
			slots:    make(chan struct{}, c.limits.Requests),
			arrivals: rate.NewLimiter(rate.Limit(c.limits.PerSecond), c.limits.Burst),
		},
		TLSConfig:         c.serverTLS(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      exchangeTimeout,
		IdleTimeout:       time.Minute,
		MaxHeaderBytes:    8 << 10,
		HTTP2:             &http.HTTP2Config{MaxConcurrentStreams: c.limits.Requests},
		ErrorLog:          log.New(io.Discard, "", 0), // It would name addresses.
	}
	logger.Info("started", "address", listener.Addr().String(), "keys", len(c.keys), "origins", len(c.origins))
	failed := make(chan error, 1)
	go func() { failed <- server.ServeTLS(netutil.LimitListener(listener, c.limits.Connections), "", "") }()
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		c.keepHouse(ctx, store, tally)
	}()
	select {
	case err = <-failed:
		err = fmt.Errorf("accept connections: %w", reason(err))
	case <-ctx.Done():
		drain, cancel := context.WithTimeout(context.WithoutCancel(ctx), drainTimeout)
		defer cancel()
		if err = reason(errors.Join(server.Shutdown(drain), server.Close())); err != nil {
			err = fmt.Errorf("finish the requests in progress: %w", err)
		}
		<-stopped
	}
	tally.flush(time.Now(), true)
	logger.Info("stopped")
	return err
}

func (c config) keepHouse(ctx context.Context, store *spent.Store, tally *Tally) {
	ticker := time.NewTicker(housekeeping)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			// Claims refuse on their own if the store fails, so a missed cleanup only delays forgetting.
			_ = store.Expire(ctx, now)
			tally.flush(now, false)
		}
	}
}
