package origin_test

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"sync"
	"testing"
	"time"

	"delight/imagegateway/internal/origin"
	"delight/imagegateway/internal/rehearsal"
)

// closing is how long a host may wait to see its connection end once a fetch gives up.
const closing = time.Second

// serve runs a test host that a listener can hold back.
func serve(t *testing.T, wrap func(net.Listener) net.Listener, handler http.HandlerFunc) (string, *x509.CertPool) {
	t.Helper()
	authority, err := rehearsal.NewAuthority("origin")
	if err != nil {
		t.Fatal(err)
	}
	identity, err := authority.Issue(rehearsal.Purpose{Names: []string{host}})
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewUnstartedServer(handler)
	server.TLS = &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{identity.TLS}}
	address := server.Listener.Addr().String()
	if wrap != nil {
		server.Listener = wrap(server.Listener)
	}
	server.StartTLS()
	t.Cleanup(server.Close)
	return address, authority.Pool()
}

func list(address string, roots *x509.CertPool, images []origin.Image, total, perHost int) *origin.Fetcher {
	return origin.NewFetcher([]origin.Origin{
		{Host: host, Address: netip.MustParseAddrPort(address), Roots: roots, Images: images},
	}, total, perHost)
}

// mute takes the first few connections and never answers their TLS hello.
type mute struct {
	net.Listener
	taken chan struct{} // Holds one value for each connection still to be taken.
	stage *stage
}

func (m *mute) Accept() (net.Conn, error) {
	for {
		connection, err := m.Listener.Accept()
		if err != nil {
			return nil, err
		}
		select {
		case <-m.taken:
			go func() {
				defer connection.Close()
				hello := make([]byte, 1)
				if _, err := io.ReadFull(connection, hello); err != nil {
					return
				}
				m.stage.reached <- struct{}{}
				_, _ = io.Copy(io.Discard, connection) // Returns once the other side closes.
				m.stage.closed <- time.Now()
			}()
		default:
			return connection, nil
		}
	}
}

// stage reports, from the host's side, when a fetch got stuck and when its connection ended.
type stage struct {
	reached chan struct{}
	closed  chan time.Time
}

func (s *stage) expectClosed(t *testing.T, returned time.Time) {
	t.Helper()
	select {
	case at := <-s.closed:
		if late := at.Sub(returned); late > closing {
			t.Errorf("the connection stayed open for %s after the fetch returned", late)
		}
	case <-time.After(closing):
		t.Errorf("the connection was still open %s after the fetch returned", closing)
	}
}

// stalling serves a photo, but gets stuck partway through its first count exchanges.
func stalling(t *testing.T, where string, count int) (*stage, string, *x509.CertPool) {
	t.Helper()
	stuck := &stage{reached: make(chan struct{}, count), closed: make(chan time.Time, count)}
	turns := make(chan struct{}, count)
	for range count {
		turns <- struct{}{}
	}
	photo, err := rehearsal.Picture("/photo/ridge.png")
	if err != nil {
		t.Fatal(err)
	}
	var wrap func(net.Listener) net.Listener
	if where == "handshake" {
		wrap = func(listener net.Listener) net.Listener { return &mute{listener, turns, stuck} }
	}
	address, roots := serve(t, wrap, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/png")
		if where != "handshake" {
			select {
			case <-turns:
				if where == "body" {
					_, _ = w.Write(photo[:100])
					_ = http.NewResponseController(w).Flush()
				}
				stuck.reached <- struct{}{}
				<-r.Context().Done()
				stuck.closed <- time.Now()
				return
			default:
			}
		}
		_, _ = w.Write(photo)
	})
	return stuck, address, roots
}

// A stalled host must lose its connection and its only turn as soon as the fetch ends, for any reason.
func TestAStalledHostLosesItsConnectionAndTurn(t *testing.T) {
	const patience = 400 * time.Millisecond
	photo := []origin.Image{{Path: "/photo/ridge.png"}}
	for _, where := range []string{"handshake", "headers", "body"} {
		for _, why := range []string{"timeout", "canceled"} {
			t.Run(where+", "+why, func(t *testing.T) {
				t.Parallel()
				stuck, address, roots := stalling(t, where, 1)
				fetcher := list(address, roots, photo, 1, 1)
				ctx, cancel := context.WithCancel(t.Context())
				defer cancel()
				if why == "timeout" {
					fetcher.SetTimeout(patience)
				}
				target, failed := find(t, fetcher, "/photo/ridge.png"), make(chan error, 1)
				started := time.Now()
				go func() {
					_, err := fetcher.Fetch(ctx, target)
					failed <- err
				}()
				<-stuck.reached
				if why == "canceled" {
					started = time.Now()
					cancel()
				}
				if err := <-failed; err == nil {
					t.Error("a stalled host succeeded")
				}
				returned := time.Now()
				if took := returned.Sub(started); took > patience+closing {
					t.Errorf("giving up took %s", took)
				}
				stuck.expectClosed(t, returned)

				fetcher.SetTimeout(origin.Timeout)
				if _, err := fetcher.Fetch(t.Context(), target); err != nil {
					t.Errorf("the turn wasn't given back: %v", err)
				}
			})
		}
	}
}

// A fetch that waited for its turn gets only what's left of its time to connect.
func TestConnectingGetsOnlyTheTimeThatWaitingLeft(t *testing.T) {
	const patience, head = 800 * time.Millisecond, 400 * time.Millisecond
	stuck, address, roots := stalling(t, "handshake", 2)
	fetcher := list(address, roots, []origin.Image{{Path: "/photo/ridge.png"}}, 1, 1)
	fetcher.SetTimeout(patience)
	target := find(t, fetcher, "/photo/ridge.png")
	var group sync.WaitGroup
	for index := range 2 {
		group.Go(func() {
			time.Sleep(time.Duration(index) * head)
			started := time.Now()
			if _, err := fetcher.Fetch(t.Context(), target); err == nil {
				t.Error("a stalled host succeeded")
			}
			if took := time.Since(started); took > patience+head/2 {
				t.Errorf("fetch %d gave up after %s, with %s to spend", index, took, patience)
			}
		})
	}
	latest := time.After(patience + head + head/2)
	for index := range 2 {
		select {
		case <-stuck.closed:
		case <-latest:
			t.Fatalf("connection %d was still open when both fetches had run out of time", index)
		}
	}
	group.Wait()
}
