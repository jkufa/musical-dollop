package rehearsal

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/textproto"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// GatewayName is the server name on the gateway's throwaway certificate.
const GatewayName = "gateway.rehearsal.test"

// Forwarded is everything the relay learned from one request, and what it passed on.
type Forwarded struct {
	Peer      string        `json:"peer"`
	Received  http.Header   `json:"received"`
	Sent      Outbound      `json:"-"`
	Body      []byte        `json:"-"`
	Bytes     int           `json:"bytes"`
	Status    int           `json:"status"`
	Reply     int           `json:"replyBytes"`
	ReplyType string        `json:"replyType"`
	Took      time.Duration `json:"took"`
}

// Outbound is the start of a request, read back from the bytes that went into the connection. Anything
// net/http adds is here too, so a check of it can't miss a header that the caller never set.
type Outbound struct {
	Line   string
	Header http.Header
}

// Check accepts the one head a relay may send. It names headers and never quotes them, because an
// unexpected value could describe the reader.
func (o Outbound) Check(path string, size int) error {
	if o.Line != "POST "+path+" HTTP/1.1" {
		return errors.New("the relay changed the request line")
	}
	expected := http.Header{
		"Connection": {"close"}, "Content-Length": {strconv.Itoa(size)}, "Content-Type": {"message/ohttp-req"},
		"Host": {GatewayName},
	}
	var odd []string
	for name := range o.Header {
		if !slices.Equal(o.Header[name], expected[name]) {
			odd = append(odd, name)
		}
	}
	for name := range expected {
		if o.Header[name] == nil {
			odd = append(odd, name)
		}
	}
	if len(odd) > 0 {
		slices.Sort(odd)
		return fmt.Errorf("the relay sent, changed or left out %s", strings.Join(odd, ", "))
	}
	return nil
}

// Relay models the documented behavior of a managed Oblivious HTTP relay: it forwards one media type
// to one gateway, drops every other header, and presents a client certificate that names the relay
// service. It takes turns between addresses, as a TCP balancer in front of two copies would.
type Relay struct {
	URL string
	// Tamper changes a request just before it leaves. Only tests that need a leaky relay set it.
	Tamper    func(*http.Request)
	server    *http.Server
	path      string
	copies    atomic.Pointer[[]string]
	turn      atomic.Uint64
	trust     *x509.CertPool
	identity  Identity
	mutex     sync.Mutex
	forwarded []Forwarded
}

// StartRelay listens on IPv6 loopback, so a reader's address never looks like the relay's own.
func StartRelay(identity Identity, trust *x509.CertPool, path string, copies ...string) (*Relay, error) {
	listener, err := net.Listen("tcp", "[::1]:0")
	if err != nil {
		return nil, err
	}
	relay := &Relay{URL: "http://" + listener.Addr().String() + "/relay", path: path, trust: trust, identity: identity}
	relay.Route(copies...)
	relay.server = &http.Server{
		Handler: relay, ReadHeaderTimeout: 5 * time.Second, ErrorLog: log.New(io.Discard, "", 0),
	}
	go func() { _ = relay.server.Serve(listener) }()
	return relay, nil
}

// Route replaces the gateway addresses.
func (r *Relay) Route(copies ...string) { r.copies.Store(&copies) }

// Close stops the relay.
func (r *Relay) Close() error { return r.server.Close() }

// Seen returns every request the relay forwarded.
func (r *Relay) Seen() []Forwarded {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	return slices.Clone(r.forwarded)
}

func (r *Relay) ServeHTTP(w http.ResponseWriter, request *http.Request) {
	started := time.Now()
	if request.Method != http.MethodPost || request.URL.Path != "/relay" ||
		request.Header.Get("Content-Type") != "message/ohttp-req" {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	body, err := io.ReadAll(io.LimitReader(request.Body, 64<<10))
	if err != nil {
		return
	}
	copies := *r.copies.Load()
	address := copies[int(r.turn.Add(1)-1)%len(copies)]
	record := Forwarded{
		Peer: request.RemoteAddr, Received: request.Header.Clone(), Body: body, Bytes: len(body),
	}
	reply, err := r.forward(request.Context(), address, body)
	record.Status, record.Reply, record.ReplyType = reply.Status, len(reply.Body), reply.Header.Get("Content-Type")
	record.Sent, record.Took = reply.Sent, time.Since(started)
	r.mutex.Lock()
	r.forwarded = append(r.forwarded, record)
	r.mutex.Unlock()
	if err != nil {
		w.WriteHeader(http.StatusBadGateway)
		return
	}
	for _, name := range []string{"Content-Type", "Content-Length"} {
		if value := reply.Header.Get(name); value != "" {
			w.Header().Set(name, value)
		}
	}
	w.WriteHeader(reply.Status)
	_, _ = w.Write(reply.Body)
}

func (r *Relay) forward(ctx context.Context, address string, body []byte) (Reply, error) {
	request, err := newPost(ctx, r.path, body)
	if err != nil {
		return Reply{}, err
	}
	if r.Tamper != nil {
		r.Tamper(request)
	}
	return Exchange(request, address, r.identity, r.trust)
}

// Reply is an unopened answer from a gateway, and the request that got it.
type Reply struct {
	Status int
	Header http.Header
	Body   []byte
	Sent   Outbound
}

// Post sends one sealed body over a fresh mutual TLS connection and never tries again.
func Post(
	ctx context.Context, address, path string, body []byte, identity Identity, trust *x509.CertPool,
) (Reply, error) {
	request, err := newPost(ctx, path, body)
	if err != nil {
		return Reply{}, err
	}
	return Exchange(request, address, identity, trust)
}

func newPost(ctx context.Context, path string, body []byte) (*http.Request, error) {
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, "https://"+GatewayName+path, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Content-Type", "message/ohttp-req")
	request.Header.Set("User-Agent", "") // Leaves the header out.
	return request, nil
}

// recorder keeps the start of what's written to a TLS connection, before encryption hides it.
type recorder struct {
	net.Conn
	mutex sync.Mutex
	start []byte
}

const maxRecorded = 16 << 10

func (r *recorder) Write(data []byte) (int, error) {
	r.mutex.Lock()
	r.start = append(r.start, data[:min(len(data), maxRecorded-len(r.start))]...)
	r.mutex.Unlock()
	return r.Conn.Write(data)
}

// outbound is empty if no whole head was written, and an empty one never passes a check.
func (r *recorder) outbound() Outbound {
	r.mutex.Lock()
	defer r.mutex.Unlock()
	reader := textproto.NewReader(bufio.NewReader(bytes.NewReader(r.start)))
	line, lineErr := reader.ReadLine()
	header, err := reader.ReadMIMEHeader()
	if lineErr != nil || err != nil {
		return Outbound{}
	}
	return Outbound{Line: line, Header: http.Header(header)}
}

// Exchange sends any request to a gateway address, for tests that need an odd one.
func Exchange(request *http.Request, address string, identity Identity, trust *x509.CertPool) (Reply, error) {
	settings := &tls.Config{MinVersion: tls.VersionTLS13, RootCAs: trust, ServerName: GatewayName}
	if identity.TLS.Certificate != nil {
		settings.Certificates = []tls.Certificate{identity.TLS}
	}
	sent := &recorder{}
	transport := &http.Transport{
		DialTLSContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			connection, err := (&net.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, "tcp", address)
			if err != nil {
				return nil, err
			}
			secured := tls.Client(connection, settings)
			if err := secured.HandshakeContext(ctx); err != nil {
				return nil, errors.Join(err, connection.Close())
			}
			sent.Conn = secured
			return sent, nil
		},
		DisableKeepAlives: true, DisableCompression: true,
	}
	defer transport.CloseIdleConnections()
	response, err := transport.RoundTrip(request)
	if err != nil {
		return Reply{Sent: sent.outbound()}, err
	}
	defer response.Body.Close()
	body, err := io.ReadAll(response.Body)
	return Reply{Status: response.StatusCode, Header: response.Header, Body: body, Sent: sent.outbound()}, err
}
