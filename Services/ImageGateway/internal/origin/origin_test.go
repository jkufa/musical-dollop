package origin_test

import (
	"bytes"
	"crypto/x509"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	"delight/imagegateway/internal/origin"
	"delight/imagegateway/internal/rehearsal"
)

const host = "images.fieldnotes.example"

var broken = []string{
	"redirect", "page", "mislabeled", "wrong-type", "vector", "empty", "missing", "partial", "compressed",
	"declared-large", "streamed-large", "headers", "cut", "unframed",
}

func start(t *testing.T, names ...string) (*rehearsal.Origin, *x509.CertPool) {
	t.Helper()
	authority, err := rehearsal.NewAuthority("origin")
	if err != nil {
		t.Fatal(err)
	}
	identity, err := authority.Issue(rehearsal.Purpose{Names: names})
	if err != nil {
		t.Fatal(err)
	}
	server, err := rehearsal.StartOrigin(identity)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = server.Close() })
	return server, authority.Pool()
}

func fetcher(address string, roots *x509.CertPool, total, perHost int) *origin.Fetcher {
	images := []origin.Image{
		{Path: "/photo/ridge.png"}, {Path: "/photo/meadow.png", Token: "c"}, {Path: "/size/huge.png"}, {Path: "/bad/slow.png"},
	}
	for _, name := range broken {
		images = append(images, origin.Image{Path: "/bad/" + name + ".png"})
	}
	return origin.NewFetcher([]origin.Origin{
		{Host: host, Address: netip.MustParseAddrPort(address), Roots: roots, Images: images},
	}, total, perHost)
}

func find(t *testing.T, fetcher *origin.Fetcher, path string) origin.Target {
	t.Helper()
	target, listed := fetcher.Find(host, path)
	if !listed {
		t.Fatalf("%s isn't listed", path)
	}
	return target
}

func TestOnlyListedTargetsExist(t *testing.T) {
	fetcher := fetcher("127.0.0.1:1", x509.NewCertPool(), 1, 1)
	for _, path := range []string{
		"/photo/ridge.png", "/photo/meadow.png?c=3F2504E0-4F89-11D3-9A0C-0305E82C3301", "/photo/meadow.png?c=" + strings.Repeat("a", 64),
	} {
		if _, listed := fetcher.Find(host, path); !listed {
			t.Errorf("%s was refused", path)
		}
	}
	for _, address := range [][2]string{
		{"images.postbox.example", "/photo/ridge.png"},
		{"", "/photo/ridge.png"},
		{"IMAGES.fieldnotes.example", "/photo/ridge.png"},
		{host + ".", "/photo/ridge.png"},
		{host + ":443", "/photo/ridge.png"},
		{"reader@" + host, "/photo/ridge.png"},
		{"127.0.0.1", "/photo/ridge.png"},
		{host, ""},
		{host, "/"},
		{host, "/photo/ridge.png?"},
		{host, "/photo/ridge.png?c=1"},
		{host, "/photo/ridge.png#c"},
		{host, "/photo/ridge.png/"},
		{host, "//photo/ridge.png"},
		{host, "/photo/../photo/ridge.png"},
		{host, "/photo/%72idge.png"},
		{host, "/Photo/ridge.png"},
		{host, "/photo/meadow.png"},
		{host, "/photo/meadow.png?"},
		{host, "/photo/meadow.png?c="},
		{host, "/photo/meadow.png?c=1&c=2"},
		{host, "/photo/meadow.png?email=reader"},
		{host, "/photo/meadow.png?c=reader@home.example"},
		{host, "/photo/meadow.png?c=a%20b"},
		{host, "/photo/meadow.png?c=" + strings.Repeat("a", 65)},
		{host, "https://" + host + "/photo/ridge.png"},
	} {
		if _, listed := fetcher.Find(address[0], address[1]); listed {
			t.Errorf("%q was listed", address)
		}
	}
}

func TestAFetchRevealsOnlyTheImage(t *testing.T) {
	server, roots := start(t, host)
	fetcher := fetcher(server.Address, roots, 1, 1)
	body, err := fetcher.Fetch(t.Context(), find(t, fetcher, "/photo/meadow.png?c=token-1"))
	expected, _ := rehearsal.Picture("/photo/meadow.png")
	if err != nil || !bytes.Equal(body, expected) {
		t.Fatalf("the photo came back wrong: %v", err)
	}
	visits, connections := server.Seen()
	if len(visits) != 1 || connections != 1 {
		t.Fatalf("one fetch made %d requests on %d connections", len(visits), connections)
	}
	visit := visits[0]
	if visit.Host != host || visit.Target != "/photo/meadow.png?c=token-1" || visit.Method != http.MethodGet {
		t.Errorf("the host saw %+v", visit)
	}
	allowed := map[string]string{
		"Accept": "image/png, image/jpeg, image/gif, image/webp", "Accept-Encoding": "identity",
		"User-Agent": "DelightImageGateway/1", "Connection": "close",
	}
	for name, values := range visit.Headers {
		if len(values) != 1 || allowed[name] != values[0] {
			t.Errorf("the host saw %s: %q", name, values)
		}
	}
}

func TestTheLargestImageArrivesWhole(t *testing.T) {
	server, roots := start(t, host)
	fetcher := fetcher(server.Address, roots, 1, 1)
	body, err := fetcher.Fetch(t.Context(), find(t, fetcher, "/size/huge.png"))
	if err != nil || len(body) < 3_900_000 || len(body) > origin.MaxImageBytes {
		t.Errorf("got %d bytes and %v", len(body), err)
	}
}

func TestEveryBadReplyFailsAfterOneRequest(t *testing.T) {
	for _, name := range broken {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			server, roots := start(t, host)
			fetcher := fetcher(server.Address, roots, 1, 1)
			if body, err := fetcher.Fetch(t.Context(), find(t, fetcher, "/bad/"+name+".png")); err == nil {
				t.Errorf("accepted %d bytes", len(body))
			}
			if visits, connections := server.Seen(); len(visits) != 1 || connections != 1 {
				t.Errorf("made %d requests on %d connections", len(visits), connections)
			}
		})
	}
}

func TestTheHostMustProveItsName(t *testing.T) {
	for name, test := range map[string]struct {
		certified string
		trusted   bool
	}{"another name": {"images.postbox.example", true}, "another authority": {host, false}} {
		t.Run(name, func(t *testing.T) {
			server, roots := start(t, test.certified)
			if !test.trusted {
				roots = x509.NewCertPool()
			}
			fetcher := fetcher(server.Address, roots, 1, 1)
			if _, err := fetcher.Fetch(t.Context(), find(t, fetcher, "/photo/ridge.png")); err == nil {
				t.Error("the fetch succeeded")
			}
			if visits, _ := server.Seen(); len(visits) != 0 {
				t.Errorf("the host learned %+v", visits)
			}
		})
	}
}

func TestSlowHostsAndUnreachableHostsGiveUp(t *testing.T) {
	server, roots := start(t, host)
	slow := fetcher(server.Address, roots, 1, 1)
	slow.SetTimeout(300 * time.Millisecond)
	started := time.Now()
	if _, err := slow.Fetch(t.Context(), find(t, slow, "/bad/slow.png")); err == nil {
		t.Error("a slow host succeeded")
	}
	if took := time.Since(started); took > 2*time.Second {
		t.Errorf("giving up took %s", took)
	}
	closed, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	address := closed.Addr().String()
	_ = closed.Close()
	gone := fetcher(address, roots, 1, 1)
	if _, err := gone.Fetch(t.Context(), find(t, gone, "/photo/ridge.png")); err == nil {
		t.Error("an unreachable host succeeded")
	}
}

func TestWaitingForATurnCountsTowardTheTimeout(t *testing.T) {
	server, roots := start(t, host)
	fetcher := fetcher(server.Address, roots, 4, 2)
	fetcher.SetTimeout(500 * time.Millisecond)
	slow := find(t, fetcher, "/bad/slow.png")
	var group sync.WaitGroup
	for range 6 {
		group.Go(func() {
			if _, err := fetcher.Fetch(t.Context(), slow); err == nil {
				t.Error("a slow host succeeded")
			}
		})
	}
	group.Wait()
	if visits, _ := server.Seen(); len(visits) > 2 {
		t.Errorf("%d fetches ran at once, with room for 2", len(visits))
	}
	if _, err := fetcher.Fetch(t.Context(), find(t, fetcher, "/photo/ridge.png")); err != nil {
		t.Errorf("the turns weren't given back: %v", err)
	}
}
