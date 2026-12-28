package gateway

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"golang.org/x/time/rate"

	"delight/imagegateway/internal/spent"
	"delight/imagegateway/internal/wire"
)

// gate is a claim store that only knows whether the gateway is paused.
type gate bool

func (g gate) Paused(context.Context) (bool, error) { return bool(g), nil }

func (gate) Claim(context.Context, []byte, time.Time, time.Time) (spent.Verdict, error) {
	return spent.Paused, nil
}

// heldGate is a paused store whose answer waits, as a slow disk's would.
type heldGate struct {
	gate
	asked, answer chan struct{}
}

func (g heldGate) Paused(ctx context.Context) (bool, error) {
	close(g.asked)
	select {
	case <-g.answer:
		return g.gate.Paused(ctx)
	case <-ctx.Done():
		return false, ctx.Err()
	}
}

// refusing returns a handler that turns every request away for one reason.
func refusing(slots, burst int, paused bool) *handler {
	return &handler{
		path: "/gateway", claims: gate(paused), now: time.Now,
		slots: make(chan struct{}, slots), arrivals: rate.NewLimiter(0, burst),
		tally: newTally(slog.New(slog.DiscardHandler), time.Now()),
	}
}

func serveTLS(t *testing.T, handler http.Handler) *httptest.Server {
	t.Helper()
	server := httptest.NewUnstartedServer(handler)
	server.EnableHTTP2 = true
	server.Config.ReadHeaderTimeout, server.Config.ReadTimeout = 5*time.Second, 10*time.Second
	server.StartTLS()
	t.Cleanup(server.Close)
	return server
}

// sender writes a request one piece at a time, which http.Transport can't do.
type sender struct {
	*tls.Conn
	replies *bufio.Reader
}

func dial(t *testing.T, server *httptest.Server) sender {
	t.Helper()
	connection, err := tls.Dial("tcp", server.Listener.Addr().String(), &tls.Config{
		MinVersion: tls.VersionTLS13, RootCAs: server.Client().Transport.(*http.Transport).TLSClientConfig.RootCAs,
		ServerName: "example.com",
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = connection.Close() })
	if err := connection.SetDeadline(time.Now().Add(20 * time.Second)); err != nil {
		t.Fatal(err)
	}
	return sender{Conn: connection, replies: bufio.NewReader(connection)}
}

func (s sender) send(t *testing.T, data []byte) {
	t.Helper()
	if _, err := s.Write(data); err != nil {
		t.Fatalf("the sender couldn't finish its request: %v", err)
	}
}

func head(extra ...string) []byte {
	return fmt.Appendf(nil, "POST /gateway HTTP/1.1\r\nHost: example.com\r\nContent-Type: %s\r\nContent-Length: %d\r\n%s\r\n",
		wire.RequestType, wire.SealedRequestBytes, strings.Join(extra, ""))
}

// expectRefusal reads one bare 503 and reports how long it took to arrive.
func (s sender) expectRefusal(t *testing.T) time.Duration {
	t.Helper()
	started := time.Now()
	response, err := http.ReadResponse(s.replies, nil)
	if err != nil {
		t.Fatalf("the refusal never arrived: %v", err)
	}
	body, err := io.ReadAll(response.Body)
	if err != nil || response.StatusCode != http.StatusServiceUnavailable || len(body) != 0 ||
		response.ContentLength != 0 || len(response.TransferEncoding) != 0 {
		t.Fatalf("got %s with %d bytes and %v", response.Status, len(body), err)
	}
	return time.Since(started)
}

func (s sender) expectClose(t *testing.T) time.Duration {
	t.Helper()
	started := time.Now()
	if rest, err := io.ReadAll(s.replies); err != nil || len(rest) != 0 {
		t.Fatalf("the connection ended with %q and %v", rest, err)
	}
	return time.Since(started)
}

const (
	closing  = "Connection: close\r\n"
	awaiting = "Expect: 100-continue\r\n"
	// prompt is far below lingerTimeout but leaves room for a busy test machine.
	prompt = lingerTimeout / 2
)

// The sender is still writing when its answer arrives. Each later write reaches a connection that a hasty
// gateway would already have closed, so the second one fails with a broken pipe.
func TestARefusedSenderCanFinishItsBody(t *testing.T) {
	t.Parallel()
	for name, handler := range map[string]*handler{
		"busy": refusing(0, 1, false), "rate": refusing(1, 0, false), "paused": refusing(1, 1, true),
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			sender := dial(t, serveTLS(t, handler))
			sender.send(t, head(closing))
			if took := sender.expectRefusal(t); took > prompt {
				t.Errorf("the refusal waited %s for the body", took)
			}
			for piece := range slices.Chunk(make([]byte, wire.SealedRequestBytes), 1_500) {
				time.Sleep(50 * time.Millisecond)
				sender.send(t, piece)
			}
			sender.expectClose(t)
		})
	}
}

// A sender may stop waiting for 100 Continue and start its body. Here a slow pause check lets that happen
// before the refusal, or the two cross on the way. Neither sender may lose its connection partway.
func TestASenderThatStopsWaitingToContinueCanFinishItsBody(t *testing.T) {
	t.Parallel()
	for name, early := range map[string]int{"before the refusal": 1_500, "as the refusal arrives": 0} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			store := heldGate{gate: true, asked: make(chan struct{}), answer: make(chan struct{})}
			handler := refusing(1, 1, true)
			handler.claims = store
			sender := dial(t, serveTLS(t, handler))
			sender.send(t, head(closing, awaiting))
			<-store.asked
			body := make([]byte, wire.SealedRequestBytes)
			if early > 0 {
				sender.send(t, body[:early])
			}
			close(store.answer)
			if took := sender.expectRefusal(t); took > prompt {
				t.Errorf("the refusal waited %s for the body", took)
			}
			if held := len(handler.slots); held != 0 {
				t.Errorf("a refused request held %d slots", held)
			}
			for piece := range slices.Chunk(body[early:], 1_000) {
				sender.send(t, piece)
				time.Sleep(100 * time.Millisecond) // Together these outlast graceTimeout.
			}
			sender.expectClose(t)
		})
	}
}

func TestARefusalDoesNotWaitForAHeldBackBody(t *testing.T) {
	t.Parallel()
	sender := dial(t, serveTLS(t, refusing(0, 1, false)))
	sender.send(t, head(closing, awaiting))
	if took := sender.expectRefusal(t) + sender.expectClose(t); took > prompt {
		t.Errorf("the refusal and close took %s", took)
	}
}

// A sender that stops partway can't hold its connection for the whole read timeout, or hold a slot at all.
func TestARefusedSenderCannotStall(t *testing.T) {
	t.Parallel()
	for name, extra := range map[string][]string{"closing": {closing}, "kept alive": nil, "awaiting": {awaiting}} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			handler := refusing(1, 0, false)
			sender := dial(t, serveTLS(t, handler))
			sender.send(t, append(head(extra...), 'x'))
			took := sender.expectRefusal(t)
			if held := len(handler.slots); held != 0 {
				t.Errorf("a refused request held %d slots", held)
			}
			// net/http can wait half a second more before it closes a connection with an unread body.
			if took += sender.expectClose(t); took > lingerTimeout+2*time.Second {
				t.Errorf("a stalled sender kept its connection for %s", took)
			}
		})
	}
}

func TestARefusalLeavesAKeptConnectionUsable(t *testing.T) {
	t.Parallel()
	sender := dial(t, serveTLS(t, refusing(0, 1, false)))
	request := append(head(), make([]byte, wire.SealedRequestBytes)...)
	sender.send(t, request)
	sender.expectRefusal(t)
	time.Sleep(lingerTimeout + 100*time.Millisecond) // The refusal's deadline mustn't outlive it.
	sender.send(t, request)
	sender.expectRefusal(t)
}

func TestARefusalOverHTTP2(t *testing.T) {
	t.Parallel()
	server := serveTLS(t, refusing(0, 1, false))
	response, err := server.Client().Post(
		server.URL+"/gateway", wire.RequestType, bytes.NewReader(make([]byte, wire.SealedRequestBytes)))
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.ProtoMajor != 2 || response.StatusCode != http.StatusServiceUnavailable {
		t.Errorf("got %s over %s", response.Status, response.Proto)
	}
}
