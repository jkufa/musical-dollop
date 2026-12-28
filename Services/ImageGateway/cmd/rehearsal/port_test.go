package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"delight/imagegateway/internal/gateway"
	"delight/imagegateway/internal/rehearsal"
)

// forwarder takes connections before it can deliver them, as a virtual machine's port forwarder may. Each
// early one gets its own treatment, and the rest go through.
type forwarder struct {
	net.Listener
	early []func(net.Conn)
	taken atomic.Int64
}

func (f *forwarder) Accept() (net.Conn, error) {
	for {
		connection, err := f.Listener.Accept()
		if err != nil {
			return nil, err
		}
		index := int(f.taken.Add(1)) - 1
		if index >= len(f.early) {
			return connection, nil
		}
		f.early[index](connection)
	}
}

func hangUp(connection net.Conn) { _ = connection.Close() }

func newStage(t *testing.T) *rehearsal.Stage {
	t.Helper()
	stage, err := rehearsal.NewStage(t.TempDir())
	must(t, err)
	t.Cleanup(func() { must(t, stage.Close()) })
	return stage
}

// unopened returns an address where nothing listens.
func unopened(t *testing.T) string {
	t.Helper()
	listener := listen(t, loopback+":0")
	must(t, listener.Close())
	return listener.Addr().String()
}

func TestACopyIsUsedOnlyOnceItsPortWorks(t *testing.T) {
	b, stage := newBench(t, ""), newStage(t)
	must(t, os.WriteFile(filepath.Join(b.folder, "calls.started"), []byte(startedLine), 0o600))
	site := &containers{name: "test", environment: os.Environ(), started: map[int]bool{}, stage: stage}
	for _, command := range []string{"run", "start"} {
		var requests atomic.Int64
		port := &forwarder{Listener: listen(t, loopback+":0"), early: []func(net.Conn){hangUp, hangUp, hangUp}}
		expected := pretendOn(t, port, stage, func(http.ResponseWriter, *http.Request) { requests.Add(1) })
		must(t, os.WriteFile(filepath.Join(b.folder, "calls.port"), []byte(expected+"\n"), 0o600))
		address, err := site.start(t.Context(), 1)
		must(t, err)
		if address != expected || requests.Load() != 0 || port.taken.Load() != 4 {
			t.Errorf("docker %s gave %s after %d connections and %d requests", command, address, port.taken.Load(), requests.Load())
		}
		if !slices.ContainsFunc(b.calls(t), func(call string) bool { return strings.HasPrefix(call, "docker "+command+" ") }) {
			t.Errorf("the site never called docker %s", command)
		}
		reply, err := rehearsal.Post(t.Context(), address, "/gateway", nil, stage.Relay, stage.Gateway.Pool())
		if err != nil || reply.Status != http.StatusOK || requests.Load() != 1 {
			t.Errorf("the first request got %d and %v", reply.Status, err)
		}
	}
}

func TestAPortCanOpenLate(t *testing.T) {
	stage, address := newStage(t), unopened(t)
	var opened atomic.Bool
	ready := make(chan error, 1)
	go func() {
		err := awaitPort(t.Context(), startLimit, address, stage)
		if err == nil && !opened.Load() {
			err = errors.New("a closed port counted as ready")
		}
		ready <- err
	}()
	select {
	case err := <-ready:
		t.Fatalf("the wait ended before the port opened: %v", err)
	case <-time.After(100 * time.Millisecond):
	}
	listener := listen(t, address)
	opened.Store(true)
	pretendOn(t, listener, stage, func(http.ResponseWriter, *http.Request) { t.Error("the wait sent a request") })
	must(t, <-ready)
}

func TestAHungHandshakeDoesNotUseUpTheWait(t *testing.T) {
	stage := newStage(t)
	port := &forwarder{Listener: listen(t, loopback+":0"), early: []func(net.Conn){
		func(connection net.Conn) { t.Cleanup(func() { _ = connection.Close() }) },
	}}
	address := pretendOn(t, port, stage, func(http.ResponseWriter, *http.Request) { t.Error("the wait sent a request") })
	must(t, awaitPort(t.Context(), startLimit, address, stage))
}

func TestAPortThatNeverOpensEndsTheWait(t *testing.T) {
	err := awaitPort(t.Context(), 100*time.Millisecond, unopened(t), newStage(t))
	if !errors.Is(err, context.DeadlineExceeded) || !errors.Is(err, syscall.ECONNREFUSED) {
		t.Errorf("the wait said %v", err)
	}
}

func TestCancelingEndsTheWaitAtOnce(t *testing.T) {
	stage := newStage(t)
	settings := gatewayTLS(t, stage)
	for name, reach := range map[string]func(net.Conn) error{
		"during the handshake": func(net.Conn) error { return nil },
		"after the handshake":  func(connection net.Conn) error { return tls.Server(connection, settings).Handshake() },
	} {
		t.Run(name, func(t *testing.T) {
			listener := listen(t, loopback+":0")
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			reached := make(chan error, 1)
			var canceled time.Time
			go func() {
				connection, err := listener.Accept()
				if err == nil {
					t.Cleanup(func() { _ = connection.Close() })
					err = reach(connection)
				}
				canceled = time.Now()
				reached <- err
				cancel()
			}()
			err := awaitPort(ctx, startLimit, listener.Addr().String(), stage)
			must(t, <-reached)
			if took := time.Since(canceled); !errors.Is(err, context.Canceled) || took > handshakeLimit/2 {
				t.Errorf("the wait ended %s after it was canceled, with %v", took, err)
			}
		})
	}
}

func TestOnlyOneLoopbackPortIsDialed(t *testing.T) {
	for _, printed := range []string{
		"", "\n", "0.0.0.0:32810", "[::]:32810", "[::1]:32810", "[::ffff:127.0.0.1]:32810", "192.0.2.9:32810", "10.0.0.5:32810",
		"127.0.0.2:32810", "localhost:32810", "127.0.0.1", "127.0.0.1:0", "127.0.0.1:65536", "127.0.0.1:https",
		"127.0.0.1:32810\n127.0.0.1:32811\n", "127.0.0.1:32810\n[::]:32810\n",
	} {
		if address, err := publishedAddress(printed); err == nil || address != "" {
			t.Errorf("%q gave %q", printed, address)
		}
	}
	address, err := publishedAddress("127.0.0.1:32810\n")
	must(t, err)
	if address != "127.0.0.1:32810" {
		t.Errorf("the address became %q", address)
	}
	b := newBench(t, "")
	must(t, os.WriteFile(filepath.Join(b.folder, "calls.started"), []byte(startedLine), 0o600))
	must(t, os.WriteFile(filepath.Join(b.folder, "calls.port"), []byte("0.0.0.0:32810\n"), 0o600))
	// Without a stage, a handshake would panic.
	site := &containers{name: "test", environment: os.Environ(), started: map[int]bool{}}
	if address, err := site.start(t.Context(), 1); err == nil || address != "" || !strings.Contains(err.Error(), "instead of one port") {
		t.Errorf("a port on every interface gave %q and %v", address, err)
	}
}

// The real gateway decides who gets in here, and its log and store show whether a wait left a trace.
func TestAWaitProvesBothIdentitiesAndLeavesNoTrace(t *testing.T) {
	stage, other := newStage(t), newStage(t)
	config, err := stage.Write("gateway.json", stage.Config())
	must(t, err)
	must(t, gateway.Init(config))
	must(t, gateway.NewKey(config, filepath.Join(stage.Folder, "key-1.json"), 1))
	before, err := gateway.Check(t.Context(), config)
	must(t, err)

	ctx, stop := context.WithCancel(t.Context())
	defer stop()
	log, err := os.Create(filepath.Join(t.TempDir(), "log"))
	must(t, err)
	defer log.Close()
	served := make(chan error, 1)
	go func() { served <- gateway.Serve(ctx, config, log) }()
	var address string
	must(t, poll(t.Context(), startLimit, func() (bool, error) {
		written, err := os.ReadFile(log.Name())
		address = startedAddress(string(written))
		return address != "", err
	}))

	must(t, awaitPort(t.Context(), startLimit, address, stage))
	const short = 200 * time.Millisecond
	neighbor := &rehearsal.Stage{Relay: stage.Neighbor, Gateway: stage.Gateway}
	if err := awaitPort(t.Context(), short, address, neighbor); err == nil || !strings.Contains(err.Error(), "remote error: tls") {
		t.Errorf("a neighbor's certificate got %v", err)
	}
	stranger := &rehearsal.Stage{Relay: stage.Relay, Gateway: other.Gateway}
	if _, unknown := errors.AsType[x509.UnknownAuthorityError](awaitPort(t.Context(), short, address, stranger)); !unknown {
		t.Error("another run's gateway counted as this one")
	}

	stop()
	must(t, <-served)
	written, err := os.ReadFile(log.Name())
	must(t, err)
	if err := checkFinishedLog(string(written)); err == nil || !strings.Contains(err.Error(), "count nothing") ||
		bytes.Count(written, []byte("\n")) != 3 {
		t.Errorf("the gateway logged %s and the check said %v", written, err)
	}
	if after, err := gateway.Check(t.Context(), config); err != nil || after != before {
		t.Errorf("the store went from %q to %q and %v", before, after, err)
	}
}
