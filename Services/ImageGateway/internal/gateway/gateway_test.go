package gateway_test

import (
	"bytes"
	"crypto/rand"
	"crypto/tls"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
	"delight/imagegateway/internal/wire"
)

func TestSealedAnswers(t *testing.T) {
	t.Parallel()
	scene := arrange(t, func(_ *scene, file *gateway.File) {
		file.Origins[0].Images = append(file.Origins[0].Images, gateway.ImageFile{Path: "/bad/redirect.png"})
	})
	copies := scene.serve(t)
	for _, path := range []string{"/photo/ridge.png", "/photo/meadow.png?c=one-use-token", "/size/medium.png", "/size/huge.png"} {
		status, body := scene.ask(t, copies.address, scene.seal(t, fieldNotes, path))
		plain, _, _ := strings.Cut(path, "?")
		expected, err := rehearsal.Picture(plain)
		check(t, err)
		if status != http.StatusOK || !bytes.Equal(body, expected) {
			t.Errorf("%s: got %d and %d bytes", path, status, len(body))
		}
	}
	scene.expect(t, copies.address, postbox, "/photo/van.png", http.StatusOK)
	scene.expectVisits(t, 5)

	scene.expect(t, copies.address, fieldNotes, "/bad/redirect.png", http.StatusBadGateway)
	scene.expectVisits(t, 6)

	scene.expect(t, copies.address, wire.CoverAuthority, wire.CoverPath, http.StatusNoContent)
	for _, address := range [][2]string{
		{"images.stranger.example", "/photo/ridge.png"}, {fieldNotes, "/photo/other.png"},
		{fieldNotes, "/photo/ridge.png?email=reader"}, {postbox, "/photo/ridge.png"},
		{"127.0.0.1", "/photo/ridge.png"}, {"169.254.169.254", "/latest/meta-data"},
		{wire.CoverAuthority, "/photo/ridge.png"},
	} {
		scene.expect(t, copies.address, address[0], address[1], http.StatusForbidden)
	}
	for _, age := range []time.Duration{-10 * time.Minute, 10 * time.Minute} {
		sealed, err := scene.reader.Seal(fieldNotes, "/photo/ridge.png", time.Now().Add(age))
		check(t, err)
		if status, _ := scene.ask(t, copies.address, sealed); status != http.StatusBadRequest {
			t.Errorf("a request from %s away got %d", age, status)
		}
	}
	noise := make([]byte, 4_096)
	_, _ = rand.Read(noise)
	for _, plaintext := range [][]byte{noise, make([]byte, 4_096)} {
		sealed, err := scene.reader.SealBytes(plaintext)
		check(t, err)
		if status, _ := scene.ask(t, copies.address, sealed); status != http.StatusBadRequest {
			t.Errorf("a malformed request got %d", status)
		}
	}
	scene.expectVisits(t, 6)
}

// The relay sees one length, one type and one earliest time for every answer that isn't a larger image.
func TestRefusalsLookLikeCovers(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := scene.serve(t)
	repeated := scene.seal(t, wire.CoverAuthority, wire.CoverPath)
	scene.ask(t, copies.address, repeated)
	stale, err := scene.reader.Seal(fieldNotes, "/photo/ridge.png", time.Now().Add(-time.Hour))
	check(t, err)
	malformed, err := scene.reader.SealBytes(make([]byte, 4_096))
	check(t, err)
	for name, sealed := range map[string]rehearsal.Sealed{
		"cover": scene.seal(t, wire.CoverAuthority, wire.CoverPath), "small image": scene.seal(t, fieldNotes, "/size/small.png"),
		"unlisted": scene.seal(t, "images.stranger.example", "/"), "repeated": repeated, "stale": stale, "malformed": malformed,
	} {
		started := time.Now()
		reply := scene.post(t, copies.address, sealed.Body)
		if took := time.Since(started); took < 250*time.Millisecond {
			t.Errorf("%s left after %s", name, took)
		}
		checkSealed(t, reply)
		if len(reply.Body) != smallReply {
			t.Errorf("%s had %d bytes", name, len(reply.Body))
		}
	}
}

func TestBareRefusals(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := scene.serve(t)
	body := scene.seal(t, fieldNotes, "/photo/ridge.png").Body
	flipped := bytes.Clone(body)
	flipped[len(flipped)-1] ^= 1
	otherKey := bytes.Clone(body)
	otherKey[0] = 9
	tests := map[string]struct {
		change func(*http.Request)
		body   []byte
		want   int
	}{
		"method":         {func(r *http.Request) { r.Method = http.MethodPut }, body, http.StatusMethodNotAllowed},
		"another path":   {func(r *http.Request) { r.URL.Path = "/other" }, body, http.StatusNotFound},
		"query":          {func(r *http.Request) { r.URL.RawQuery = "url=https://images.stranger.example" }, body, http.StatusNotFound},
		"no type":        {func(r *http.Request) { r.Header.Del("Content-Type") }, body, http.StatusUnsupportedMediaType},
		"another type":   {func(r *http.Request) { r.Header.Set("Content-Type", "image/png") }, body, http.StatusUnsupportedMediaType},
		"type parameter": {func(r *http.Request) { r.Header.Set("Content-Type", wire.RequestType+"; a=b") }, body, http.StatusUnsupportedMediaType},
		"two types":      {func(r *http.Request) { r.Header.Add("Content-Type", wire.RequestType) }, body, http.StatusUnsupportedMediaType},
		"encoding":       {func(r *http.Request) { r.Header.Set("Content-Encoding", "gzip") }, body, http.StatusUnsupportedMediaType},
		"short":          {nil, body[1:], http.StatusBadRequest},
		"empty":          {nil, nil, http.StatusBadRequest},
		"long":           {nil, append(bytes.Clone(body), 0), http.StatusRequestEntityTooLarge},
		"huge chunked":   {func(r *http.Request) { r.ContentLength = -1 }, make([]byte, 1<<20), http.StatusUnprocessableEntity},
		"flipped bit":    {nil, flipped, http.StatusUnprocessableEntity},
		"another key":    {nil, otherKey, http.StatusUnprocessableEntity},
		"noise":          {nil, make([]byte, wire.SealedRequestBytes), http.StatusUnprocessableEntity},
	}
	for name, test := range tests {
		request, err := http.NewRequestWithContext(
			t.Context(), http.MethodPost, "https://"+rehearsal.GatewayName+"/gateway", bytes.NewReader(test.body))
		check(t, err)
		request.Header.Set("Content-Type", wire.RequestType)
		if test.change != nil {
			test.change(request)
		}
		reply, err := rehearsal.Exchange(request, copies.address, scene.Relay, scene.Gateway.Pool())
		if err != nil || reply.Status != test.want || len(reply.Body) != 0 {
			t.Errorf("%s: got %d, %d bytes and %v, want %d", name, reply.Status, len(reply.Body), err, test.want)
		}
		checkHeaders(t, reply.Header, "")
	}
	scene.expectVisits(t, 0)
	if status, _ := scene.ask(t, copies.address, scene.seal(t, fieldNotes, "/photo/ridge.png")); status != http.StatusOK {
		t.Errorf("a normal request then got %d", status)
	}
}

// Every stranger's key is pinned or signed as the case needs, so each check has to work by itself.
func TestOnlyTheConfiguredRelayConnects(t *testing.T) {
	t.Parallel()
	var imposter, server rehearsal.Identity
	scene := arrange(t, func(scene *scene, file *gateway.File) {
		others, err := rehearsal.NewAuthority("stranger")
		check(t, err)
		imposter, err = others.Issue(rehearsal.Purpose{Client: true})
		check(t, err)
		server, err = scene.Clients.Issue(rehearsal.Purpose{Names: []string{rehearsal.GatewayName}})
		check(t, err)
		file.Relay.Keys = []string{scene.Relay.Pin, scene.Expired.Pin, imposter.Pin, server.Pin}
	})
	copies := scene.serve(t)
	body := scene.seal(t, fieldNotes, "/photo/ridge.png").Body
	for name, identity := range map[string]rehearsal.Identity{
		"no certificate": {}, "a neighbor from the same authority": scene.Neighbor,
		"an expired certificate": scene.Expired, "another authority": imposter, "a server certificate": server,
	} {
		request, err := http.NewRequestWithContext(
			t.Context(), http.MethodPost, "https://"+rehearsal.GatewayName+"/gateway", bytes.NewReader(body))
		check(t, err)
		request.Header.Set("Content-Type", wire.RequestType)
		for _, header := range []string{"X-Forwarded-Client-Cert", "X-Client-Cert", "X-Relay-Key", "Authorization"} {
			request.Header.Set(header, scene.Relay.Pin)
		}
		if reply, err := rehearsal.Exchange(request, copies.address, identity, scene.Gateway.Pool()); err == nil {
			t.Errorf("%s got a reply with status %d", name, reply.Status)
		}
	}
	old := &tls.Config{
		MaxVersion: tls.VersionTLS12, RootCAs: scene.Gateway.Pool(), ServerName: rehearsal.GatewayName,
		Certificates: []tls.Certificate{scene.Relay.TLS},
	}
	if connection, err := tls.Dial("tcp", copies.address, old); err == nil {
		_ = connection.Close()
		t.Error("the gateway accepted TLS 1.2")
	}
	scene.expectVisits(t, 0)
	if status, _ := scene.ask(t, copies.address, scene.seal(t, wire.CoverAuthority, wire.CoverPath)); status != http.StatusNoContent {
		t.Errorf("the configured relay got %d", status)
	}
	totals := copies.totals(t)
	if totals["cover"] != 1.0 || totals["final"] != true || len(totals) != 7 {
		t.Errorf("a stranger reached the handler: %v", totals)
	}
}

func TestOneHTTP2ConnectionCarriesManyRequests(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := scene.serve(t)
	var connections atomic.Int32
	transport := &http.Transport{
		ForceAttemptHTTP2: true,
		TLSClientConfig: &tls.Config{
			MinVersion: tls.VersionTLS13, RootCAs: scene.Gateway.Pool(), ServerName: rehearsal.GatewayName,
			Certificates: []tls.Certificate{scene.Relay.TLS},
			VerifyConnection: func(state tls.ConnectionState) error {
				connections.Add(1)
				if state.DidResume {
					return errors.New("the gateway resumed a session")
				}
				return nil
			},
		},
	}
	defer transport.CloseIdleConnections()
	send := func(sealed rehearsal.Sealed) {
		request, err := http.NewRequestWithContext(
			t.Context(), http.MethodPost, "https://"+copies.address+"/gateway", bytes.NewReader(sealed.Body))
		if err != nil {
			t.Error(err)
			return
		}
		request.Header.Set("Content-Type", wire.RequestType)
		response, err := transport.RoundTrip(request)
		if err != nil {
			t.Error(err)
			return
		}
		defer response.Body.Close()
		reply, err := io.ReadAll(response.Body)
		if err != nil || response.ProtoMajor != 2 || response.StatusCode != http.StatusOK {
			t.Errorf("got %s, %s and %v", response.Proto, response.Status, err)
			return
		}
		if status, _, err := sealed.Open(reply); status != http.StatusNoContent || err != nil {
			t.Errorf("a cover got %d and %v", status, err)
		}
	}
	send(scene.seal(t, wire.CoverAuthority, wire.CoverPath))
	var group sync.WaitGroup
	for range 24 {
		sealed := scene.seal(t, wire.CoverAuthority, wire.CoverPath)
		group.Go(func() { send(sealed) })
	}
	group.Wait()
	if count := connections.Load(); count != 1 {
		t.Errorf("the requests used %d connections", count)
	}
}

func TestOneRequestIsFetchedOnceAcrossCopiesAndRestarts(t *testing.T) {
	t.Parallel()
	const senders = 24
	scene := arrange(t, nil)
	copies := []*running{scene.serve(t), scene.serve(t)}
	sealed := scene.seal(t, fieldNotes, "/photo/meadow.png?c=one-use-token")
	var accepted, refused atomic.Int32
	var group sync.WaitGroup
	for index := range senders {
		group.Go(func() {
			switch status, _ := scene.ask(t, copies[index%2].address, sealed); status {
			case http.StatusOK:
				accepted.Add(1)
			case http.StatusBadRequest:
				refused.Add(1)
			}
		})
	}
	group.Wait()
	if accepted.Load() != 1 || refused.Load() != senders-1 {
		t.Errorf("%d copies were accepted and %d refused", accepted.Load(), refused.Load())
	}
	scene.expectVisits(t, 1)
	for _, running := range copies {
		check(t, running.stop())
	}
	again := scene.serve(t)
	if status, _ := scene.ask(t, again.address, sealed); status != http.StatusBadRequest {
		t.Errorf("a restarted gateway answered %d", status)
	}
	scene.expect(t, again.address, fieldNotes, "/photo/ridge.png", http.StatusOK)
	scene.expectVisits(t, 2)
}

func TestAnUnusableStoreRefusesEverything(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := scene.serve(t)
	db, err := sql.Open("sqlite", filepath.Join(scene.Folder, "claims.db"))
	check(t, err)
	defer db.Close()
	db.SetMaxOpenConns(1)
	run := func(statement string) {
		t.Helper()
		_, err := db.Exec(statement)
		check(t, err)
	}
	run("BEGIN IMMEDIATE")
	scene.expect(t, copies.address, fieldNotes, "/photo/ridge.png", http.StatusServiceUnavailable)
	run("ROLLBACK")
	scene.expect(t, copies.address, fieldNotes, "/photo/ridge.png", http.StatusOK)
	scene.expectVisits(t, 1)
	run("DROP TABLE claims")
	scene.expect(t, copies.address, fieldNotes, "/photo/ridge.png", http.StatusServiceUnavailable)
	run("DROP TABLE state")
	reply := scene.post(t, copies.address, scene.seal(t, fieldNotes, "/photo/ridge.png").Body)
	if reply.Status != http.StatusServiceUnavailable || len(reply.Body) != 0 {
		t.Errorf("a gateway without a store answered %d", reply.Status)
	}
	scene.expectVisits(t, 1)
}

func TestPauseStopsEveryCopyAndLosesNothing(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := []*running{scene.serve(t), scene.serve(t)}
	sealed := scene.seal(t, fieldNotes, "/photo/ridge.png")
	check(t, gateway.SetPaused(t.Context(), scene.config, true))
	for _, running := range copies {
		if reply := scene.post(t, running.address, sealed.Body); reply.Status != http.StatusServiceUnavailable || len(reply.Body) != 0 {
			t.Errorf("a paused copy answered %d", reply.Status)
		}
	}
	if summary, err := gateway.Check(t.Context(), scene.config); err != nil || !strings.HasPrefix(summary, "ok: paused") {
		t.Errorf("check said %q, %v", summary, err)
	}
	scene.expectVisits(t, 0)
	check(t, gateway.SetPaused(t.Context(), scene.config, false))
	if status, _ := scene.ask(t, copies[1].address, sealed); status != http.StatusOK {
		t.Errorf("after resuming, the unused request got %d", status)
	}
	scene.expectVisits(t, 1)
}

func TestLimitsHold(t *testing.T) {
	for name, test := range map[string]struct {
		limits       gateway.Limits
		bare, sealed int
	}{
		"rate":   {gateway.Limits{PerSecond: 1, Burst: 2}, http.StatusServiceUnavailable, 0},
		"daily":  {gateway.Limits{Daily: 2}, 0, http.StatusServiceUnavailable},
		"claims": {gateway.Limits{Claims: 2}, 0, http.StatusServiceUnavailable},
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			scene := arrange(t, func(_ *scene, file *gateway.File) { file.Limits = test.limits })
			copies := scene.serve(t)
			sealed := make([]rehearsal.Sealed, 5)
			for index := range sealed {
				sealed[index] = scene.seal(t, fieldNotes, "/photo/ridge.png")
			}
			var accepted, refused atomic.Int32
			var group sync.WaitGroup
			for _, request := range sealed {
				group.Go(func() {
					reply := scene.post(t, copies.address, request.Body)
					if reply.Status != http.StatusOK {
						if reply.Status == test.bare {
							refused.Add(1)
						}
						return
					}
					switch status, _, _ := request.Open(reply.Body); status {
					case http.StatusOK:
						accepted.Add(1)
					case test.sealed:
						refused.Add(1)
					}
				})
			}
			group.Wait()
			visits, _ := scene.Origin.Seen()
			if accepted.Load() != 2 || refused.Load() != 3 || len(visits) != 2 {
				t.Errorf("%d accepted, %d refused and %d fetched", accepted.Load(), refused.Load(), len(visits))
			}
		})
	}
}

func TestBusyRequestsAreTurnedAway(t *testing.T) {
	t.Parallel()
	scene := arrange(t, func(_ *scene, file *gateway.File) {
		file.Limits.Requests = 1
		file.Origins[0].Images = append(file.Origins[0].Images, gateway.ImageFile{Path: "/bad/slow.png"})
	})
	copies := scene.serve(t)
	slow := scene.seal(t, fieldNotes, "/bad/slow.png")
	started := time.Now()
	done := make(chan int)
	go func() {
		status, _ := scene.ask(t, copies.address, slow)
		done <- status
	}()
	for visits, _ := scene.Origin.Seen(); len(visits) == 0 && time.Since(started) < 5*time.Second; visits, _ = scene.Origin.Seen() {
		time.Sleep(10 * time.Millisecond)
	}
	if reply := scene.post(t, copies.address, scene.seal(t, fieldNotes, "/photo/ridge.png").Body); reply.Status != http.StatusServiceUnavailable {
		t.Errorf("a second request got %d", reply.Status)
	}
	if status := <-done; status != http.StatusBadGateway {
		t.Errorf("the slow image got %d", status)
	}
	if took := time.Since(started); took < 8*time.Second || took > 10*time.Second {
		t.Errorf("a slow host held its place for %s", took)
	}
	scene.expect(t, copies.address, fieldNotes, "/photo/ridge.png", http.StatusOK)
}

// Clients that connect and stall lose their place, so they can't hold every connection.
func TestStalledClientsAreDropped(t *testing.T) {
	t.Parallel()
	scene := arrange(t, func(_ *scene, file *gateway.File) { file.Limits.Connections = 1 })
	copies := scene.serve(t)
	silent, err := net.Dial("tcp", copies.address)
	check(t, err)
	defer silent.Close()
	time.Sleep(100 * time.Millisecond)
	started := time.Now()
	scene.expect(t, copies.address, wire.CoverAuthority, wire.CoverPath, http.StatusNoContent)
	if took := time.Since(started); took < 3*time.Second || took > 8*time.Second {
		t.Errorf("the next connection waited %s", took)
	}

	partial, err := tls.Dial("tcp", copies.address, &tls.Config{
		MinVersion: tls.VersionTLS13, RootCAs: scene.Gateway.Pool(), ServerName: rehearsal.GatewayName,
		Certificates: []tls.Certificate{scene.Relay.TLS},
	})
	check(t, err)
	defer partial.Close()
	_, err = fmt.Fprintf(partial, "POST /gateway HTTP/1.1\r\nHost: %s\r\nContent-Type: %s\r\nContent-Length: %d\r\n\r\nx",
		rehearsal.GatewayName, wire.RequestType, wire.SealedRequestBytes)
	check(t, err)
	check(t, partial.SetDeadline(time.Now().Add(13*time.Second)))
	if answer, err := io.ReadAll(partial); err != nil || bytes.HasPrefix(answer, []byte("HTTP/1.1 200")) {
		t.Errorf("a stalled body ended with %q and %v", answer, err)
	}
	scene.expectVisits(t, 0)
}

func TestStoppingFinishesTheRequestsInProgress(t *testing.T) {
	t.Parallel()
	scene := arrange(t, nil)
	copies := scene.serve(t)
	sealed := scene.seal(t, fieldNotes, "/photo/ridge.png")
	done := make(chan int)
	go func() {
		status, _ := scene.ask(t, copies.address, sealed)
		done <- status
	}()
	for visits, _ := scene.Origin.Seen(); len(visits) == 0; visits, _ = scene.Origin.Seen() {
		time.Sleep(time.Millisecond)
	}
	check(t, copies.stop())
	if status := <-done; status != http.StatusOK {
		t.Errorf("the request in progress got %d", status)
	}
	if connection, err := net.Dial("tcp", copies.address); err == nil {
		_ = connection.Close()
		t.Error("the port is still open")
	}
}

// Everything that could name a reader, message or image is planted here, then looked for.
func TestLogsAndStoreDescribeNoRequest(t *testing.T) {
	t.Parallel()
	const token = "planted-token-7"
	scene := arrange(t, nil)
	copies := scene.serve(t)
	scene.expect(t, copies.address, fieldNotes, "/photo/meadow.png?c="+token, http.StatusOK)
	scene.expect(t, copies.address, "planted.stranger.example", "/planted-path", http.StatusForbidden)
	scene.expect(t, copies.address, wire.CoverAuthority, wire.CoverPath, http.StatusNoContent)
	_, _ = rehearsal.Post(t.Context(), copies.address, "/planted-path", nil, scene.Relay, scene.Gateway.Pool())
	_, _ = rehearsal.Post(t.Context(), copies.address, "/gateway", nil, scene.Neighbor, scene.Gateway.Pool())
	checkStoreOmits(t, scene.Folder, []string{token, "planted", "example", "photo", "invalid", "127.0.0.1"})
	check(t, copies.stop())
	checkStoreOmits(t, scene.Folder, []string{token, "planted", "example", "photo", "invalid", "127.0.0.1"})

	lines := copies.logs.lines(t)
	allowed := map[string][]string{
		"started": {"address", "keys", "origins"}, "stopped": {},
		"totals": {"hour", "final", "image", "unlisted", "cover", "misdirected", "reply65568"},
	}
	if len(lines) != len(allowed) {
		t.Errorf("wrote %d lines", len(lines))
	}
	for _, line := range lines {
		names, known := allowed[line["msg"].(string)]
		for name := range line {
			if !known || !slices.Contains(append(names, "time", "level", "msg"), name) {
				t.Errorf("an unexpected log field: %v", line)
			}
		}
	}
}
