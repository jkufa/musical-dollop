package rehearsal

import (
	"bytes"
	"crypto/tls"
	"io"
	"log"
	"net"
	"net/http"
	"slices"
	"strconv"
	"sync"
	"time"
)

// Hosts are the two synthetic image hosts in the Mac preview's mail. Neither name exists in DNS.
var Hosts = []string{"images.fieldnotes.example", "images.postbox.example"}

// Visit is everything an image host learned from one request.
type Visit struct {
	Host    string      `json:"host"`
	Target  string      `json:"target"`
	Method  string      `json:"method"`
	Peer    string      `json:"peer"`
	Headers http.Header `json:"headers"`
}

// Origin serves both test hosts over TLS and remembers every request and connection.
type Origin struct {
	Address     string
	server      *http.Server
	mutex       sync.Mutex
	visits      []Visit
	connections int
	pictures    map[string][]byte
}

// StartOrigin listens on loopback with a certificate for its hosts.
func StartOrigin(identity Identity) (*Origin, error) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	origin := &Origin{Address: listener.Addr().String(), pictures: map[string][]byte{}}
	origin.server = &http.Server{
		Handler:   origin,
		TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{identity.TLS}},
		// This limits the TLS handshake too. It outlasts the gateway's 8 seconds for a whole fetch, so a slow
		// one ends at the gateway's limit and not here.
		ReadHeaderTimeout: 10 * time.Second,
		ErrorLog:          log.New(io.Discard, "", 0),
		ConnState: func(_ net.Conn, state http.ConnState) {
			if state == http.StateNew {
				origin.mutex.Lock()
				origin.connections++
				origin.mutex.Unlock()
			}
		},
	}
	go func() { _ = origin.server.ServeTLS(listener, "", "") }()
	return origin, nil
}

// Close stops the host.
func (o *Origin) Close() error { return o.server.Close() }

// Seen returns every request so far and the number of connections, including any that sent nothing.
func (o *Origin) Seen() ([]Visit, int) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	return slices.Clone(o.visits), o.connections
}

func (o *Origin) picture(path string) []byte {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	if picture, drawn := o.pictures[path]; drawn {
		return picture
	}
	picture, err := Picture(path)
	if err != nil {
		return nil
	}
	o.pictures[path] = picture
	return picture
}

// ServeHTTP answers with a picture, or misbehaves in the way the path names.
func (o *Origin) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	o.mutex.Lock()
	o.visits = append(o.visits, Visit{
		Host: r.Host, Target: r.RequestURI, Method: r.Method, Peer: r.RemoteAddr, Headers: r.Header.Clone(),
	})
	o.mutex.Unlock()
	picture := o.picture("/photo/ridge.png")
	reply := func(kind string, body []byte) {
		w.Header().Set("Content-Type", kind)
		w.Header().Set("Content-Length", strconv.Itoa(len(body)))
		_, _ = w.Write(body)
	}
	switch r.URL.Path {
	case "/bad/redirect.png":
		http.Redirect(w, r, "/photo/ridge.png", http.StatusFound)
	case "/bad/page.png":
		reply("text/html", []byte("<p>Not an image</p>"))
	case "/bad/mislabeled.png":
		reply("image/png", []byte("<p>Not an image</p>"))
	case "/bad/wrong-type.png":
		reply("image/jpeg", picture)
	case "/bad/vector.png":
		reply("image/svg+xml", []byte("<svg xmlns='http://www.w3.org/2000/svg'/>"))
	case "/bad/empty.png":
		reply("image/png", nil)
	case "/bad/missing.png":
		http.NotFound(w, r)
	case "/bad/partial.png":
		w.Header().Set("Content-Type", "image/png")
		w.WriteHeader(http.StatusPartialContent)
		_, _ = w.Write(picture)
	case "/bad/compressed.png":
		w.Header().Set("Content-Encoding", "gzip")
		reply("image/png", picture)
	case "/bad/declared-large.png":
		reply("image/png", append(bytes.Clone(picture), make([]byte, 4_000_001-len(picture))...))
	case "/bad/streamed-large.png":
		w.Header().Set("Content-Type", "image/png")
		_, _ = w.Write(picture)
		_ = http.NewResponseController(w).Flush()
		_, _ = w.Write(make([]byte, 4_000_001-len(picture)))
	case "/bad/headers.png":
		w.Header().Set("X-Filler", string(bytes.Repeat([]byte("a"), 32<<10)))
		reply("image/png", picture)
	case "/bad/cut.png", "/bad/unframed.png":
		o.hangUp(w, r.URL.Path == "/bad/cut.png", picture)
	case "/bad/slow.png":
		select {
		case <-time.After(12 * time.Second):
			reply("image/png", picture)
		case <-r.Context().Done():
		}
	default:
		if picture := o.picture(r.URL.Path); picture != nil {
			reply(http.DetectContentType(picture), picture)
			return
		}
		http.NotFound(w, r)
	}
}

// hangUp drops the connection partway through a declared length, or after a reply that never gave one.
func (o *Origin) hangUp(w http.ResponseWriter, declared bool, picture []byte) {
	connection, buffer, err := http.NewResponseController(w).Hijack()
	if err != nil {
		return
	}
	defer connection.Close()
	head := "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n"
	if declared {
		head += "Content-Length: " + strconv.Itoa(len(picture)+1) + "\r\n"
	}
	_, _ = buffer.WriteString(head + "Connection: close\r\n\r\n")
	_, _ = buffer.Write(picture)
	_ = buffer.Flush()
}
