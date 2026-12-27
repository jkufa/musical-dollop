package gateway_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
	"delight/imagegateway/internal/wire"
)

const (
	fieldNotes = "images.fieldnotes.example"
	postbox    = "images.postbox.example"
	smallReply = 65_568
)

// scene is one configured gateway with its test hosts and a reader that holds its public key.
type scene struct {
	*rehearsal.Stage
	config string
	reader *rehearsal.Reader
}

// logs collects what a gateway wrote while other goroutines still use it.
type logs struct {
	mutex  sync.Mutex
	buffer bytes.Buffer
}

func (l *logs) Write(data []byte) (int, error) {
	l.mutex.Lock()
	defer l.mutex.Unlock()
	return l.buffer.Write(data)
}

func (l *logs) lines(t testing.TB) []map[string]any {
	t.Helper()
	l.mutex.Lock()
	defer l.mutex.Unlock()
	var lines []map[string]any
	for line := range bytes.Lines(l.buffer.Bytes()) {
		var decoded map[string]any
		if err := json.Unmarshal(line, &decoded); err != nil {
			t.Fatalf("a log line isn't JSON: %q", line)
		}
		lines = append(lines, decoded)
	}
	return lines
}

type running struct {
	address string
	logs    *logs
	stop    func() error
}

func check(t testing.TB, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

// arrange writes a working configuration, after change has adjusted it.
func arrange(t testing.TB, change func(*scene, *gateway.File)) *scene {
	t.Helper()
	stage, err := rehearsal.NewStage(t.TempDir())
	check(t, err)
	t.Cleanup(func() { _ = stage.Close() })
	scene := &scene{Stage: stage}
	file := stage.Config()
	if change != nil {
		change(scene, &file)
	}
	scene.config, err = stage.Write("gateway.json", file)
	check(t, err)
	check(t, gateway.Init(scene.config))
	check(t, gateway.NewKey(scene.config, filepath.Join(stage.Folder, "key-1.json"), 1))
	scene.reader = scene.exportedReader(t)
	return scene
}

func (s *scene) exportedReader(t testing.TB) *rehearsal.Reader {
	t.Helper()
	encoded, err := gateway.ExportKey(s.config, "https://relay.example/path")
	check(t, err)
	var export gateway.Export
	check(t, json.Unmarshal(encoded, &export))
	reader, err := rehearsal.NewReader(export.KeyConfiguration)
	check(t, err)
	return reader
}

func (s *scene) serve(t testing.TB) *running {
	t.Helper()
	ctx, cancel := context.WithCancel(context.Background())
	output, done := &logs{}, make(chan error, 1)
	go func() { done <- gateway.Serve(ctx, s.config, output) }()
	stop := sync.OnceValue(func() error {
		cancel()
		return <-done
	})
	t.Cleanup(func() { _ = stop() })
	for deadline := time.Now().Add(10 * time.Second); time.Now().Before(deadline); time.Sleep(5 * time.Millisecond) {
		select {
		case err := <-done:
			done <- err
			t.Fatalf("the gateway didn't start: %v", err)
		default:
		}
		if lines := output.lines(t); len(lines) > 0 {
			return &running{address: lines[0]["address"].(string), logs: output, stop: stop}
		}
	}
	t.Fatal("the gateway never reported that it started")
	return nil
}

func (s *scene) post(t testing.TB, address string, body []byte) rehearsal.Reply {
	t.Helper()
	reply, err := rehearsal.Post(t.Context(), address, "/gateway", body, s.Relay, s.Gateway.Pool())
	if err != nil {
		t.Errorf("the relay couldn't reach the gateway: %v", err)
	}
	return reply
}

func (s *scene) seal(t testing.TB, authority, path string) rehearsal.Sealed {
	t.Helper()
	sealed, err := s.reader.Seal(authority, path, time.Now())
	check(t, err)
	return sealed
}

// ask sends one request and checks that its answer looks like every other sealed answer.
func (s *scene) ask(t testing.TB, address string, sealed rehearsal.Sealed) (int, []byte) {
	t.Helper()
	reply := s.post(t, address, sealed.Body)
	if reply.Status != http.StatusOK {
		t.Errorf("the outer status was %d", reply.Status)
		return 0, nil
	}
	checkSealed(t, reply)
	status, body, err := sealed.Open(reply.Body)
	if err != nil {
		t.Errorf("the reply didn't open: %v", err)
	}
	return status, body
}

func checkSealed(t testing.TB, reply rehearsal.Reply) {
	t.Helper()
	if !slices.Contains(wire.SealedReplyBytes(), len(reply.Body)) {
		t.Errorf("a sealed reply had %d bytes", len(reply.Body))
	}
	checkHeaders(t, reply.Header, wire.ResponseType)
}

func checkHeaders(t testing.TB, header http.Header, contentType string) {
	t.Helper()
	for name := range header {
		if !slices.Contains([]string{"Cache-Control", "Content-Length", "Content-Type", "Connection", "Date"}, name) {
			t.Errorf("the gateway sent %s", name)
		}
	}
	if got := header.Get("Content-Type"); got != contentType {
		t.Errorf("the reply's type was %q", got)
	}
}

func (s *scene) expect(t testing.TB, address, authority, path string, want int) {
	t.Helper()
	if status, _ := s.ask(t, address, s.seal(t, authority, path)); status != want {
		t.Errorf("%s%s: got %d, want %d", authority, path, status, want)
	}
}

func (s *scene) expectVisits(t testing.TB, want int) {
	t.Helper()
	if visits, connections := s.Origin.Seen(); len(visits) != want || connections != want {
		t.Errorf("the test hosts saw %d requests on %d connections, want %d", len(visits), connections, want)
	}
}

// totals stops the gateway and returns what it counted.
func (r *running) totals(t testing.TB) map[string]any {
	t.Helper()
	check(t, r.stop())
	for _, line := range r.logs.lines(t) {
		if line["msg"] == "totals" {
			return line
		}
	}
	t.Fatal("the gateway stopped without totals")
	return nil
}

func checkStoreOmits(t testing.TB, folder string, planted []string) {
	t.Helper()
	entries, err := filepath.Glob(filepath.Join(folder, "claims.db*"))
	check(t, err)
	for _, entry := range entries {
		content, err := os.ReadFile(entry)
		check(t, err)
		for _, value := range planted {
			if strings.Contains(string(content), value) {
				t.Errorf("%s holds %q", filepath.Base(entry), value)
			}
		}
	}
}
