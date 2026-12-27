package main

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"regexp"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"delight/imagegateway/internal/rehearsal"
	"delight/imagegateway/internal/wire"
)

const (
	startedLine = `{"time":"2026-12-26T16:42:14.92Z","level":"INFO","msg":"started","address":"127.0.0.1:62404","keys":1,"origins":5}` + "\n"
	totalsLine  = `{"time":"2026-12-26T16:42:45.21Z","level":"INFO","msg":"totals","final":true,"hour":"2026-12-26T16","image":104,"reply65568":61}` + "\n"
	stoppedLine = `{"time":"2026-12-26T16:42:45.22Z","level":"INFO","msg":"stopped"}` + "\n"
)

// shutdown is a site whose copies write last when they're told to stop.
type shutdown struct {
	site
	last    string
	stopped map[int]bool
}

func (s *shutdown) logs(_ context.Context, number int) (string, error) {
	if s.stopped[number] {
		return startedLine + s.last, nil
	}
	return startedLine, nil
}

func (s *shutdown) stop(_ context.Context, number int, _ syscall.Signal) (int, error) {
	s.stopped[number] = true
	return 0, nil
}

func (s *shutdown) stored(context.Context) (map[string][]byte, error) {
	return map[string][]byte{"claims.db": []byte("SQLite")}, nil
}

// pretend serves a stage's gateway certificate and returns the address.
func pretend(t *testing.T, stage *rehearsal.Stage, answer http.HandlerFunc) string {
	t.Helper()
	return pretendOn(t, listen(t, loopback+":0"), stage, answer)
}

func pretendOn(t *testing.T, listener net.Listener, stage *rehearsal.Stage, answer http.HandlerFunc) string {
	t.Helper()
	gateway := &httptest.Server{Listener: listener, Config: &http.Server{Handler: answer}, TLS: gatewayTLS(t, stage)}
	gateway.StartTLS()
	t.Cleanup(gateway.Close)
	return listener.Addr().String()
}

func gatewayTLS(t *testing.T, stage *rehearsal.Stage) *tls.Config {
	t.Helper()
	certificate, err := tls.LoadX509KeyPair(filepath.Join(stage.Folder, "gateway.pem"), filepath.Join(stage.Folder, "gateway.key"))
	must(t, err)
	return &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{certificate}}
}

func listen(t *testing.T, address string) net.Listener {
	t.Helper()
	listener, err := net.Listen("tcp", address)
	must(t, err)
	t.Cleanup(func() { _ = listener.Close() })
	return listener
}

// rehearsed is a show with real stand-ins around a gateway that only pretends.
func rehearsed(t *testing.T, site site) *show {
	t.Helper()
	stage, err := rehearsal.NewStage(t.TempDir())
	must(t, err)
	t.Cleanup(func() { must(t, stage.Close()) })
	gateway := pretend(t, stage, func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.Copy(io.Discard, r.Body)
		time.Sleep(250 * time.Millisecond)
		w.Header().Set("Content-Type", wire.ResponseType)
		_, _ = w.Write(make([]byte, smallReply))
	})
	relay, err := rehearsal.StartRelay(stage.Relay, stage.Gateway.Pool(), "/gateway", gateway)
	must(t, err)
	t.Cleanup(func() { must(t, relay.Close()) })
	private, err := wire.NewPrivateKey()
	must(t, err)
	key, err := wire.LoadKey(1, private)
	must(t, err)
	reader, err := rehearsal.NewReader(key.Configuration())
	must(t, err)
	return &show{
		report: &Report{}, evidence: t.TempDir(), folder: t.TempDir(),
		stage: stage, site: site, relay: relay, reader: reader,
	}
}

func perform(ctx context.Context, acts []act) error {
	for _, act := range acts {
		if _, err := act.run(ctx); err != nil {
			return fmt.Errorf("%s: %w", act.name, err)
		}
	}
	return nil
}

func TestTheEndingReadsWhatShutdownWrites(t *testing.T) {
	totals := func(field string) string { return strings.Replace(totalsLine, `"image":104`, field, 1) + stoppedLine }
	for name, test := range map[string]struct{ last, failure string }{
		"usual totals":        {totalsLine + stoppedLine, ""},
		"planted host":        {totals(`"host":"` + rehearsal.Hosts[0] + `"`), `unexpected "host"`},
		"planted host name":   {totals(`"` + rehearsal.Hosts[0] + `":1`), "unexpected"},
		"planted address":     {totals(`"peer":"192.0.2.9:4000"`), `unexpected "peer"`},
		"fraction of a count": {totals(`"seconds":1.5`), `unexpected "seconds"`},
		"field after totals":  {totalsLine + strings.Replace(stoppedLine, "}", `,"token":"planted"}`, 1), `unexpected "token"`},
		"another line":        {totalsLine + `{"msg":"request","image":1}` + "\n" + stoppedLine, "unexpected"},
		"loose text":          {totalsLine + "panic\n" + stoppedLine, "isn't JSON"},
		"cut log":             {totalsLine, "ends before"},
		"no last lines":       {"", "ends before"},
	} {
		t.Run(name, func(t *testing.T) {
			s := rehearsed(t, &shutdown{last: test.last, stopped: map[int]bool{}})
			err := perform(t.Context(), s.ending())
			if test.failure == "" {
				must(t, err)
			} else if err == nil || !strings.Contains(err.Error(), test.failure) {
				t.Errorf("the ending said %v", err)
			}
			if err != nil && strings.Contains(err.Error(), "192.0.2.9") {
				t.Errorf("the check repeated a value: %v", err)
			}
		})
	}
}

func TestAFinishedLogEndsWithTotals(t *testing.T) {
	const (
		hourly = `{"time":"2026-12-26T17:00:14.92Z","level":"INFO","msg":"totals","final":false,"hour":"2026-12-26T16","image":3,"reply65568":3}` + "\n"
		idle   = `{"time":"2026-12-26T17:00:20.21Z","level":"INFO","msg":"totals","final":true,"hour":"2026-12-26T17"}` + "\n"
		end    = `{"time":"2026-12-26T17:00:20.22Z","level":"INFO","msg":"stopped"}` + "\n"
		every  = `{"time":"2026-12-26T16:42:45.21Z","level":"INFO","msg":"totals","final":true,"hour":"2026-12-26T16","misdirected":1,` +
			`"unreadable":1,"busy":1,"stopped":1,"cover":1,"image":1,"malformed":1,"repeated":1,"stale":1,"full":1,` +
			`"exhausted":1,"storeError":1,"unlisted":1,"fetchError":1,"abandoned":1,"reply65568":1,"reply262176":1,` +
			`"reply1048608":1,"reply4194336":1}` + "\n"
	)
	const finished = startedLine + totalsLine + stoppedLine
	without := func(field string) string {
		if !strings.Contains(finished, field) {
			t.Fatalf("no line has %s", field)
		}
		return strings.Replace(finished, field, "", 1)
	}
	with := func(field string) string { return strings.Replace(finished, `"image":104`, field, 1) }
	for name, test := range map[string]struct{ log, failure string }{
		"one run":                           {finished, ""},
		"every counter":                     {startedLine + every + stoppedLine, ""},
		"hourly totals":                     {startedLine + hourly + totalsAt("17:00:20.21") + end, ""},
		"nothing since the hour":            {startedLine + hourly + idle + end, ""},
		"restart after a kill":              {startedLine + finished, ""},
		"kill after hourly totals":          {startedLine + hourly + finished, ""},
		"restart after a clean stop":        {finished + finished, ""},
		"no totals":                         {startedLine + stoppedLine, "without final totals"},
		"no totals after a restart":         {startedLine + hourly + startedLine + end, "without final totals"},
		"no totals after a second run":      {finished + startedLine + stoppedLine, "without final totals"},
		"only hourly totals":                {startedLine + hourly + end, "without final totals"},
		"hourly at the instant of shutdown": {startedLine + strings.Replace(hourly, "17:00:14.92", "17:00:20.22", 1) + end, "without final totals"},
		"two final totals":                  {startedLine + totalsLine + totalsLine + stoppedLine, "outside a run"},
		"no shutdown marker":                {without(`,"final":true`), `no "final"`},
		"numeric shutdown marker":           {strings.Replace(finished, `"final":true`, `"final":1`, 1), `unexpected "final"`},
		"nothing counted":                   {startedLine + idle + end, "count nothing"},
		"nothing counted since a restart":   {startedLine + hourly + startedLine + idle + end, "count nothing"},
		"restart that never stopped":        {finished + startedLine, "ends before"},
		"killed for good":                   {startedLine + hourly, "ends before"},
		"second stop":                       {finished + stoppedLine, "without final totals"},
		"totals before a start":             {totalsLine + stoppedLine, "outside a run"},
		"totals after a stop":               {finished + totalsLine + stoppedLine, "outside a run"},
		"empty log":                         {"", "ends before"},
		"empty line of JSON":                {startedLine + "null\n" + totalsLine + stoppedLine, `no "msg"`},
		"no time":                           {without(`"time":"2026-12-26T16:42:45.21Z",`), `no "time"`},
		"no level":                          {without(`"level":"INFO",`), `no "level"`},
		"no message":                        {without(`,"msg":"stopped"`), `no "msg"`},
		"no address":                        {without(`,"address":"127.0.0.1:62404"`), `no "address"`},
		"no keys":                           {without(`,"keys":1`), `no "keys"`},
		"no origins":                        {without(`,"origins":5`), `no "origins"`},
		"no hour":                           {without(`,"hour":"2026-12-26T16"`), `no "hour"`},
		"numeric request ID":                {with(`"requestId":7`), `unexpected "requestId"`},
		"unknown counter":                   {with(`"seconds":7`), `unexpected "seconds"`},
		"unknown reply size":                {with(`"reply65536":7`), `unexpected "reply65536"`},
		"another line's field":              {with(`"keys":1`), `unexpected "keys"`},
		"counter in capitals":               {with(`"Image":7`), `unexpected "Image"`},
		"counter as text":                   {with(`"image":"104"`), `unexpected "image"`},
		"counter of zero":                   {with(`"image":0`), `unexpected "image"`},
		"counter below zero":                {with(`"image":-1`), `unexpected "image"`},
		"counter when stopping":             {strings.Replace(finished, `"msg":"stopped"`, `"msg":"stopped","image":1`, 1), `unexpected "image"`},
	} {
		t.Run(name, func(t *testing.T) {
			err := checkFinishedLog(test.log)
			if test.failure == "" {
				must(t, err)
			} else if err == nil || !strings.Contains(err.Error(), test.failure) {
				t.Errorf("the check said %v", err)
			}
		})
	}
}

func totalsAt(clock string) string {
	return strings.NewReplacer("16:42:45.21", clock, `"2026-12-26T16"`, `"2026-12-26T`+clock[:2]+`"`).Replace(totalsLine)
}

// The field check could be loosened one day. The search has to find a planted value in the last lines anyway.
func TestTheLastSearchCoversTheFinalTotals(t *testing.T) {
	site := &shutdown{last: totalsLine + `{"msg":"stopped","note":"` + rehearsal.Hosts[1] + `"}` + "\n", stopped: map[int]bool{}}
	s := rehearsed(t, site)
	ending := s.ending()
	must(t, perform(t.Context(), ending[:1]))
	site.stopped[1], site.stopped[2] = true, true
	if err := perform(t.Context(), ending[len(ending)-1:]); err == nil || !strings.Contains(err.Error(), " holds ") {
		t.Errorf("the last search said %v", err)
	}
}

func TestTheRelayViewReadsTheWire(t *testing.T) {
	send := func(t *testing.T, s *show) {
		t.Helper()
		sealed, err := s.seal(wire.CoverAuthority, wire.CoverPath)
		must(t, err)
		// The stand-in gateway's reply is zeros, so it can't open. Only what the relay sent matters here.
		if _, _, err := s.send(t.Context(), sealed); err == nil {
			t.Error("a reply of zeros opened")
		}
	}
	s := rehearsed(t, nil)
	if _, err := s.relayView(t.Context()); err == nil {
		t.Error("a relay that saw nothing passed")
	}
	send(t, s)
	_, err := s.relayView(t.Context())
	must(t, err)
	s.relay.Tamper = func(r *http.Request) { r.Header.Set("X-Planted", "planted-value") }
	send(t, s)
	if _, err := s.relayView(t.Context()); err == nil || !strings.Contains(err.Error(), "X-Planted") ||
		strings.Contains(err.Error(), "planted-value") {
		t.Errorf("a leaky relay got %v", err)
	}
}

// roomy is a site whose copies always use 84 MB.
type roomy struct{ site }

func (roomy) memory(context.Context, int) (int, error) { return 84 << 20, nil }

func TestTheLargestImagesReportTheirTimes(t *testing.T) {
	const usual = http.StatusOK
	for name, test := range map[string]struct {
		// answers are the first statuses to seal, and 0 hangs up. Every later request gets an image.
		answers []int
		report  string
	}{
		"all arrive": {nil, `^180 images of 4 MB, 60 at once, sampled up to 84 MB in one copy, rounds took \d+\.\ds, \d+\.\ds, \d+\.\ds$`},
		"the gateway and relay both answer 502": {
			[]int{http.StatusBadGateway, usual, 0, http.StatusBadGateway},
			`^only 177 of 180 images arrived, rounds took \d+\.\ds, \d+\.\ds, \d+\.\ds, ` +
				`the gateway answered 502 \(2 misses after \d+\.\ds to \d+\.\ds\), the relay answered 502 \(1 miss after \d+\.\ds\)$`,
		},
	} {
		t.Run(name, func(t *testing.T) {
			s := rehearsed(t, roomy{})
			private, err := wire.NewPrivateKey()
			must(t, err)
			key, err := wire.LoadKey(1, private)
			must(t, err)
			opener, err := wire.NewOpener([]*wire.Key{key})
			must(t, err)
			s.reader, err = rehearsal.NewReader(key.Configuration())
			must(t, err)
			var turn atomic.Int64
			s.relay.Route(pretend(t, s.stage, func(w http.ResponseWriter, r *http.Request) {
				status, body := usual, []byte("image")
				if index := int(turn.Add(1)) - 1; index < len(test.answers) {
					status = test.answers[index]
				}
				if status == 0 {
					panic(http.ErrAbortHandler)
				}
				if status != usual {
					body = nil
				}
				sealed, err := io.ReadAll(r.Body)
				if err != nil {
					return
				}
				request, err := opener.Open(sealed)
				if err != nil {
					return
				}
				if reply, err := request.Seal(status, body); err == nil {
					_, _ = w.Write(reply)
				}
			}))
			report, err := s.memory(t.Context())
			if (err != nil) != (test.answers != nil) {
				t.Errorf("the check passed or failed wrongly: %v", err)
			}
			if err != nil {
				report = err.Error()
			}
			if !regexp.MustCompile(test.report).MatchString(report) {
				t.Errorf("the check said %q", report)
			}
			if sent := turn.Load(); sent != 180 {
				t.Errorf("180 images took %d requests", sent)
			}
		})
	}
}

func TestMissesStayShortAndNameNoAddress(t *testing.T) {
	failed := []trip{
		{8_260 * time.Millisecond, replyStatus{code: http.StatusBadGateway, gateway: true}},
		{8_040 * time.Millisecond, replyStatus{code: http.StatusBadGateway, gateway: true}},
		{90 * time.Millisecond, replyStatus{code: http.StatusBadGateway}},
	}
	for port := range 100 {
		failed = append(failed, trip{time.Duration(port) * 100 * time.Millisecond, fmt.Errorf("broken: %w", &net.OpError{
			Op: "read", Net: "tcp", Addr: &net.TCPAddr{IP: net.IPv6loopback, Port: 50_000 + port}, Err: syscall.ECONNRESET,
		})})
	}
	const expected = "connection failed (100 misses after 0.0s to 9.9s), " +
		"the gateway answered 502 (2 misses after 8.0s to 8.3s), the relay answered 502 (1 miss after 0.1s)"
	if report := misses(failed); report != expected {
		t.Errorf("the misses were %q", report)
	}
}

func TestMissesNeverCopyNestedOrArbitraryErrors(t *testing.T) {
	nested := &net.OpError{Op: "read", Err: &net.OpError{
		Op: "dial", Addr: &net.TCPAddr{IP: net.IPv4(192, 0, 2, 12), Port: 12345},
		Err: errors.New("https://images.example/private/path"),
	}}
	if why := missReason(nested); why != "connection failed" {
		t.Error("a nested error did not use the fixed connection label")
	}
	var failures []trip
	for i := range 180 {
		failures = append(failures, trip{time.Second, fmt.Errorf("untrusted-%d-%s", i, strings.Repeat("x", 4096))})
		if why := missReason(replyStatus{code: 600 + i}); why != "unexpected HTTP status" {
			t.Error("unrecognized status did not use the fallback")
		}
	}
	if got := misses(failures); got != "request failed (180 misses after 1.0s to 1.0s)" {
		t.Errorf("untrusted errors produced %d bytes instead of a single summary", len(got))
	}
}
