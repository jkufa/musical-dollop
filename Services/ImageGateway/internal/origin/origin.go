// Package origin fetches the few test images an operator has listed, and nothing else.
package origin

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"slices"
	"strings"
	"time"
)

const (
	// MaxImageBytes matches the reader's own limit and fits the largest reply.
	MaxImageBytes = 4_000_000
	// Timeout covers waiting for a turn, connecting, TLS, headers and the whole body.
	Timeout = 8 * time.Second

	userAgent      = "DelightImageGateway/1"
	maxHeaderBytes = 16 << 10
	maxTokenBytes  = 64
)

var (
	errUnusable = errors.New("the origin didn't return a complete, supported image")
	imageTypes  = []string{"image/png", "image/jpeg", "image/gif", "image/webp"}
)

// Image is one listed asset. Token names the single query parameter it takes, if any.
type Image struct {
	Path  string
	Token string
}

// Origin is a test host at a fixed address. The gateway never looks its name up.
type Origin struct {
	Host    string
	Address netip.AddrPort
	Roots   *x509.CertPool
	Images  []Image
}

// Target is a listed image, ready to fetch. Only Find makes one.
type Target struct {
	site  *site
	path  string
	query string
}

type site struct {
	host      string
	images    map[string]string
	transport *http.Transport
	turns     chan struct{}
}

// Fetcher holds every listed origin and shares out a fixed number of fetches.
type Fetcher struct {
	sites   map[string]*site
	turns   chan struct{}
	timeout time.Duration
}

// NewFetcher allows at most total fetches at once, and perHost of them to one origin.
func NewFetcher(origins []Origin, total, perHost int) *Fetcher {
	fetcher := &Fetcher{sites: map[string]*site{}, turns: make(chan struct{}, total), timeout: Timeout}
	for _, origin := range origins {
		images := make(map[string]string, len(origin.Images))
		for _, image := range origin.Images {
			images[image.Path] = image.Token
		}
		fetcher.sites[origin.Host] = &site{
			host: origin.Host, images: images, transport: transport(origin), turns: make(chan struct{}, perHost),
		}
	}
	return fetcher
}

func transport(origin Origin) *http.Transport {
	dialer := net.Dialer{KeepAlive: -1}
	return &http.Transport{
		Proxy: nil,
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return dialer.DialContext(ctx, "tcp", origin.Address.String())
		},
		TLSClientConfig: &tls.Config{
			MinVersion: tls.VersionTLS12, RootCAs: origin.Roots, ServerName: origin.Host,
		},
		DisableKeepAlives:      true,
		DisableCompression:     true,
		MaxResponseHeaderBytes: maxHeaderBytes,
	}
}

// Find matches an authority and path against the list, byte for byte.
func (f *Fetcher) Find(authority, path string) (Target, bool) {
	site := f.sites[authority]
	if site == nil {
		return Target{}, false
	}
	path, query, hasQuery := strings.Cut(path, "?")
	token, listed := site.images[path]
	if !listed || hasQuery != (token != "") {
		return Target{}, false
	}
	if hasQuery {
		value, named := strings.CutPrefix(query, token+"=")
		if !named || !isToken(value) {
			return Target{}, false
		}
	}
	return Target{site: site, path: path, query: query}, true
}

func isToken(value string) bool {
	return value != "" && len(value) <= maxTokenBytes && !strings.ContainsFunc(value, func(r rune) bool {
		return !(r == '-' || r >= '0' && r <= '9' || r >= 'A' && r <= 'Z' || r >= 'a' && r <= 'z')
	})
}

// Fetch asks the origin once. Every failure looks the same to the caller. The connection is closed
// before the turns are given back, so a stalled host can't hold more connections than it has turns.
func (f *Fetcher) Fetch(ctx context.Context, target Target) ([]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, f.timeout)
	defer cancel()
	for _, turns := range []chan struct{}{target.site.turns, f.turns} {
		select {
		case turns <- struct{}{}:
			defer func() { <-turns }()
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	request := (&http.Request{
		Method: http.MethodGet,
		URL:    &url.URL{Scheme: "https", Host: target.site.host, Path: target.path, RawQuery: target.query},
		Host:   target.site.host,
		Header: http.Header{
			"Accept":          {strings.Join(imageTypes, ", ")},
			"Accept-Encoding": {"identity"},
			"User-Agent":      {userAgent},
		},
	}).WithContext(ctx)
	// Transport.RoundTrip connects in the background and can carry on after ctx ends. NewClientConn
	// connects under ctx. Its connection never retries, follows a redirect or keeps a cookie.
	connection, err := target.site.transport.NewClientConn(ctx, "https", net.JoinHostPort(target.site.host, "443"))
	if err != nil {
		return nil, err
	}
	defer connection.Close()
	response, err := connection.RoundTrip(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	return image(response)
}

func image(response *http.Response) ([]byte, error) {
	encoding := response.Header.Get("Content-Encoding")
	mediaType, _, err := mime.ParseMediaType(response.Header.Get("Content-Type"))
	// Without a length or chunked framing, a cut connection looks like the end of the image.
	framed := response.ContentLength >= 0 || slices.Contains(response.TransferEncoding, "chunked")
	if err != nil || response.StatusCode != http.StatusOK || !framed ||
		response.ContentLength > MaxImageBytes || encoding != "" && encoding != "identity" ||
		!slices.Contains(imageTypes, mediaType) {
		return nil, errUnusable
	}
	var body bytes.Buffer
	if response.ContentLength > 0 {
		body.Grow(int(response.ContentLength) + bytes.MinRead)
	}
	read, err := body.ReadFrom(io.LimitReader(response.Body, MaxImageBytes+1))
	if err != nil {
		return nil, err
	}
	if read > MaxImageBytes || http.DetectContentType(body.Bytes()) != mediaType || !isComplete(mediaType, body.Bytes()) {
		return nil, errUnusable
	}
	return body.Bytes(), nil
}
