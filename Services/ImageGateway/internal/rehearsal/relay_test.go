package rehearsal

import (
	"bytes"
	"crypto/tls"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

const sealedBytes = 4_151

// arrived is a request as a gateway saw it.
type arrived struct {
	line   string
	header http.Header
}

// standIn is a TLS server in the gateway's place that reports what reaches it.
func standIn(t *testing.T) (*Authority, Identity, string, <-chan arrived) {
	t.Helper()
	servers, err := NewAuthority("gateway")
	if err != nil {
		t.Fatal(err)
	}
	clients, err := NewAuthority("relay")
	if err != nil {
		t.Fatal(err)
	}
	server, err := servers.Issue(Purpose{Names: []string{GatewayName}})
	if err != nil {
		t.Fatal(err)
	}
	client, err := clients.Issue(Purpose{Client: true})
	if err != nil {
		t.Fatal(err)
	}
	arrivals := make(chan arrived, 8)
	gateway := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		header := r.Header.Clone()
		header.Set("Host", r.Host)
		arrivals <- arrived{line: r.Method + " " + r.RequestURI + " " + r.Proto, header: header}
		w.Header().Set("Content-Type", "message/ohttp-res")
		_, _ = w.Write([]byte("sealed"))
	}))
	gateway.TLS = &tls.Config{
		MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{server.TLS},
		ClientAuth: tls.RequireAndVerifyClientCert, ClientCAs: clients.Pool(),
	}
	gateway.StartTLS()
	t.Cleanup(gateway.Close)
	return servers, client, gateway.Listener.Addr().String(), arrivals
}

// ask sends one request with everything a real client might add, and returns the relay's record of it.
func ask(t *testing.T, relay *Relay) Forwarded {
	t.Helper()
	request, err := http.NewRequestWithContext(
		t.Context(), http.MethodPost, relay.URL, bytes.NewReader(make([]byte, sealedBytes)))
	if err != nil {
		t.Fatal(err)
	}
	for name, value := range map[string]string{
		"Content-Type": "message/ohttp-req", "User-Agent": "planted-agent", "Cookie": "planted=1",
		"X-Forwarded-For": "planted-address", "Accept-Language": "planted-language",
	} {
		request.Header.Set(name, value)
	}
	response, err := (&http.Client{Timeout: 10 * time.Second}).Do(request)
	if err != nil {
		t.Fatal(err)
	}
	_ = response.Body.Close()
	seen := relay.Seen()
	return seen[len(seen)-1]
}

func TestTheRelayRecordsWhatReachesTheGateway(t *testing.T) {
	servers, client, address, arrivals := standIn(t)
	relay, err := StartRelay(client, servers.Pool(), "/gateway", address)
	if err != nil {
		t.Fatal(err)
	}
	defer relay.Close()
	forwarded := ask(t, relay)
	arrival := <-arrivals
	if forwarded.Sent.Line != arrival.line || !maps.EqualFunc(
		forwarded.Sent.Header, arrival.header, func(sent, seen []string) bool { return strings.Join(sent, "\n") == strings.Join(seen, "\n") },
	) {
		t.Errorf("recorded %v, but the gateway saw %v", forwarded.Sent, arrival)
	}
	if err := forwarded.Sent.Check("/gateway", sealedBytes); err != nil {
		t.Error(err)
	}
	if forwarded.Received.Get("X-Forwarded-For") == "" {
		t.Error("the relay never got the planted headers, so this proved nothing")
	}
}

func TestALeakyRelayFailsTheCheck(t *testing.T) {
	servers, client, address, _ := standIn(t)
	for name, test := range map[string]struct {
		tamper func(*http.Request)
		named  string
	}{
		"extra header":      {func(r *http.Request) { r.Header.Set("X-Forwarded-For", "planted-value") }, "X-Forwarded-For"},
		"library's default": {func(r *http.Request) { r.Header.Del("User-Agent") }, "User-Agent"},
		"changed type":      {func(r *http.Request) { r.Header.Set("Content-Type", "planted-value") }, "Content-Type"},
		"second value":      {func(r *http.Request) { r.Header.Add("Content-Type", "planted-value") }, "Content-Type"},
		"changed host":      {func(r *http.Request) { r.Host = "planted-value.example" }, "Host"},
		"no length":         {func(r *http.Request) { r.ContentLength = -1 }, "Content-Length, Transfer-Encoding"},
		"query":             {func(r *http.Request) { r.URL.RawQuery = "planted-value" }, "request line"},
	} {
		t.Run(name, func(t *testing.T) {
			relay, err := StartRelay(client, servers.Pool(), "/gateway", address)
			if err != nil {
				t.Fatal(err)
			}
			defer relay.Close()
			relay.Tamper = test.tamper
			err = ask(t, relay).Sent.Check("/gateway", sealedBytes)
			if err == nil || !strings.Contains(err.Error(), test.named) {
				t.Errorf("the check said %v", err)
			} else if strings.Contains(err.Error(), "planted-value") {
				t.Errorf("the check repeated a value: %v", err)
			}
		})
	}
}

func TestARequestThatNeverLeftFailsTheCheck(t *testing.T) {
	servers, client, address, _ := standIn(t)
	stranger, err := NewAuthority("stranger")
	if err != nil {
		t.Fatal(err)
	}
	reply, err := Post(t.Context(), address, "/gateway", nil, client, stranger.Pool())
	if err == nil {
		t.Error("an unknown server was trusted")
	}
	if reply.Sent.Check("/gateway", 0) == nil {
		t.Error("nothing was sent, and the check passed")
	}
	// The recording stops at its limit, however much is sent.
	reply, err = Post(t.Context(), address, "/gateway", make([]byte, 1<<20), client, servers.Pool())
	if err != nil || reply.Sent.Check("/gateway", 1<<20) != nil {
		t.Errorf("a large request wasn't recorded: %v", err)
	}
}
