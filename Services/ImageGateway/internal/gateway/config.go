// Package gateway turns sealed requests from one relay into fetches of listed test images.
package gateway

import (
	"bytes"
	"cmp"
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"

	"delight/imagegateway/internal/origin"
	"delight/imagegateway/internal/spent"
	"delight/imagegateway/internal/wire"
)

// File is the JSON an operator writes. Relative paths start from the file's own folder.
type File struct {
	// Rehearsal swaps the address rule. Off, origins must be public. On, they must be local.
	Rehearsal bool   `json:"rehearsal,omitempty"`
	Listen    string `json:"listen"`
	// Path is where the relay posts. It's routing, not a credential.
	Path  string      `json:"path"`
	TLS   Certificate `json:"tls"`
	Relay Relay       `json:"relay"`
	// Keys are gateway private keys, newest first. Exports use the first.
	Keys    []string     `json:"keys"`
	Store   string       `json:"store"`
	Origins []OriginFile `json:"origins"`
	Limits  Limits       `json:"limits"`
}

// Certificate is the gateway's own server identity.
type Certificate struct {
	Certificate string `json:"certificate"`
	Key         string `json:"key"`
}

// Relay names who may connect. The authority alone isn't enough: it may sign for other clients too.
type Relay struct {
	Authority string `json:"authority"`
	// Keys are "sha256/" and the Base64 SHA-256 of each accepted client key's SubjectPublicKeyInfo.
	Keys []string `json:"keys"`
}

// OriginFile lists what one test host may be asked for.
type OriginFile struct {
	Host      string      `json:"host"`
	Address   string      `json:"address"`
	Authority string      `json:"authority"`
	Images    []ImageFile `json:"images"`
}

// ImageFile is one path. Token names the only query parameter the path takes.
type ImageFile struct {
	Path  string `json:"path"`
	Token string `json:"token,omitempty"`
}

// Limits bound one copy's work, except Claims and Daily, which every copy of a store shares.
type Limits struct {
	Connections int `json:"connections,omitempty"`
	Requests    int `json:"requests,omitempty"`
	Fetches     int `json:"fetches,omitempty"`
	HostFetches int `json:"hostFetches,omitempty"`
	PerSecond   int `json:"perSecond,omitempty"`
	Burst       int `json:"burst,omitempty"`
	Claims      int `json:"claims,omitempty"`
	Daily       int `json:"daily,omitempty"`
}

type limit struct {
	name              string
	value             *int
	standard, ceiling int
}

func (l *Limits) all() []limit {
	return []limit{
		{"connections", &l.Connections, 128, 1_024},
		{"requests", &l.Requests, 32, 128},
		{"fetches", &l.Fetches, 16, 32},
		{"hostFetches", &l.HostFetches, 8, 32},
		{"perSecond", &l.PerSecond, 20, 200},
		{"burst", &l.Burst, 80, 400},
		{"claims", &l.Claims, 32_768, 262_144},
		{"daily", &l.Daily, 20_000, 1_000_000},
	}
}

type config struct {
	listen      string
	path        string
	certificate tls.Certificate
	clients     *x509.CertPool
	pins        map[[sha256.Size]byte]bool
	keys        []*wire.Key
	storePath   string
	storeID     string
	origins     []origin.Origin
	limits      Limits
}

var (
	pathShape  = regexp.MustCompile(`^(/[A-Za-z0-9._~-]+)+$`)
	hostShape  = regexp.MustCompile(`^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$`)
	tokenShape = regexp.MustCompile(`^[A-Za-z0-9_-]{1,32}$`)
	// relayShape says where a relay address may hold each character, because Go's parser is looser. It has no
	// place for credentials, a fragment or an escaped host.
	relayShape = regexp.MustCompile(`^(?i:https?)://(\[[0-9A-Fa-f:.]+\])?[A-Za-z0-9._~:!$&'()*+,;=-]*` +
		`([/?][A-Za-z0-9._~:/?@!$&'()*+,;=%-]*)?$`)
)

const (
	maxConfigBytes = 1 << 20
	maxKeys        = 2
	maxPins        = 4
	maxOrigins     = 16
	maxImages      = 64
)

func readFile(path string) (File, error) {
	var file File
	opened, err := os.Open(path)
	if err != nil {
		return file, fmt.Errorf("read the configuration: %w", reason(err))
	}
	defer opened.Close()
	content, err := io.ReadAll(io.LimitReader(opened, maxConfigBytes))
	if err != nil {
		return file, fmt.Errorf("read the configuration: %w", reason(err))
	}
	decoder := json.NewDecoder(bytes.NewReader(content))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&file); err != nil {
		return file, fmt.Errorf("read the configuration: %w", misread(content, err))
	}
	if _, err := decoder.Token(); !errors.Is(err, io.EOF) {
		return file, errors.New("read the configuration: unexpected content after it ends")
	}
	folder, err := filepath.Abs(filepath.Dir(path))
	if err != nil {
		return file, fmt.Errorf("find the configuration's folder: %w", reason(err))
	}
	paths := []*string{&file.TLS.Certificate, &file.TLS.Key, &file.Relay.Authority, &file.Store}
	for index := range file.Keys {
		paths = append(paths, &file.Keys[index])
	}
	for index := range file.Origins {
		paths = append(paths, &file.Origins[index].Authority)
	}
	for _, name := range paths {
		if *name != "" && !filepath.IsAbs(*name) {
			*name = filepath.Join(folder, *name)
		}
	}
	return file, nil
}

// Startup errors go to the system log, so they say which field is wrong and never what it holds. Errors
// from the standard library quote paths, addresses, names and numbers. The next three functions stand
// between those and the operator.

// at names the field that an error is about.
func at(field string, err error) error {
	if err == nil {
		return nil
	}
	return fmt.Errorf("%s: %w", field, err)
}

// reason keeps why the system refused something and drops the path or address it was about.
func reason(err error) error {
	var number syscall.Errno
	switch {
	case err == nil:
		return nil
	case errors.As(err, &number):
		return number
	case errors.Is(err, context.DeadlineExceeded):
		return context.DeadlineExceeded
	}
	return errors.New("the system gave no reason")
}

// misread says where JSON stopped making sense. Field names come from File, never from the content.
func misread(content []byte, err error) error {
	line := func(offset int64) int {
		return 1 + bytes.Count(content[:min(int(offset), len(content))], []byte("\n"))
	}
	var syntax *json.SyntaxError
	var mismatch *json.UnmarshalTypeError
	switch {
	case errors.As(err, &syntax):
		return fmt.Errorf("line %d isn't valid JSON", line(syntax.Offset))
	case errors.As(err, &mismatch):
		return fmt.Errorf("%s on line %d has the wrong type", cmp.Or(mismatch.Field, "the value"), line(mismatch.Offset))
	case errors.Is(err, io.EOF), errors.Is(err, io.ErrUnexpectedEOF):
		return errors.New("the JSON is empty or cut short")
	}
	return errors.New("it has a field name this version doesn't know")
}

// load checks everything it can before the gateway opens a port, and reports every problem at once.
func load(path string) (config, error) {
	file, err := readFile(path)
	if err != nil {
		return config{}, err
	}
	loaded := config{listen: file.Listen, path: file.Path, storePath: file.Store, limits: file.Limits}
	var problems []error
	check := func(err error) { problems = append(problems, err) }
	if _, err := netip.ParseAddrPort(file.Listen); err != nil {
		check(at("listen", errors.New("use an IP address and port")))
	}
	if !pathShape.MatchString(file.Path) {
		check(at("path", errors.New("use an absolute path without a query")))
	}
	loaded.certificate, err = file.TLS.load()
	check(err)
	loaded.clients, err = readRoots(file.Relay.Authority)
	check(at("relay.authority", err))
	loaded.pins, err = readPins(file.Relay.Keys)
	check(err)
	loaded.keys, loaded.storeID, err = readKeys(file.Keys)
	check(err)
	if file.Store == "" {
		check(at("store", errors.New("name the claim store")))
	}
	loaded.origins, err = readOrigins(file.Origins, file.Rehearsal)
	check(err)
	check(loaded.limits.settle())
	return loaded, errors.Join(problems...)
}

func (l *Limits) settle() error {
	for _, limit := range l.all() {
		if *limit.value == 0 {
			*limit.value = limit.standard
		}
		if *limit.value < 1 || *limit.value > limit.ceiling {
			return at("limits."+limit.name, fmt.Errorf("use a number between 1 and %d", limit.ceiling))
		}
	}
	return nil
}

func (l Limits) store() spent.Limits { return spent.Limits{Claims: l.Claims, Daily: l.Daily} }

func (c Certificate) load() (tls.Certificate, error) {
	certificate, err := os.ReadFile(c.Certificate)
	if err != nil {
		return tls.Certificate{}, at("tls.certificate", reason(err))
	}
	key, err := readPrivate(c.Key)
	if err != nil {
		return tls.Certificate{}, at("tls.key", err)
	}
	pair, err := tls.X509KeyPair(certificate, key)
	if err != nil {
		return tls.Certificate{}, at("tls", errors.New("use a PEM certificate and the PEM private key that matches it"))
	}
	return pair, nil
}

func readRoots(path string) (*x509.CertPool, error) {
	encoded, err := os.ReadFile(path)
	if err != nil {
		return nil, reason(err)
	}
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(encoded) {
		return nil, errors.New("the file holds no PEM certificate")
	}
	return roots, nil
}

func readPins(values []string) (map[[sha256.Size]byte]bool, error) {
	if len(values) == 0 || len(values) > maxPins {
		return nil, at("relay.keys", fmt.Errorf("list between 1 and %d client keys", maxPins))
	}
	pins := make(map[[sha256.Size]byte]bool, len(values))
	for index, value := range values {
		encoded, prefixed := strings.CutPrefix(value, "sha256/")
		digest, err := base64.StdEncoding.Strict().DecodeString(encoded)
		if !prefixed || err != nil || len(digest) != sha256.Size {
			return nil, at(
				fmt.Sprintf("relay.keys[%d]", index),
				errors.New("use sha256/ and the Base64 SHA-256 of the client's public key"))
		}
		pins[[sha256.Size]byte(digest)] = true
	}
	return pins, nil
}

func readOrigins(files []OriginFile, rehearsal bool) ([]origin.Origin, error) {
	if len(files) == 0 || len(files) > maxOrigins {
		return nil, at("origins", fmt.Errorf("list between 1 and %d origins", maxOrigins))
	}
	seen := map[string]bool{wire.CoverAuthority: true}
	origins := make([]origin.Origin, 0, len(files))
	for index, file := range files {
		field := fmt.Sprintf("origins[%d]", index)
		parsed, err := file.parse(field, rehearsal)
		if err == nil && seen[file.Host] {
			err = at(field+".host", errors.New("each host needs its own entry"))
		}
		if err != nil {
			return nil, err
		}
		seen[file.Host] = true
		origins = append(origins, parsed)
	}
	return origins, nil
}

func (o OriginFile) parse(field string, rehearsal bool) (origin.Origin, error) {
	if !hostShape.MatchString(o.Host) || len(o.Host) > 253 {
		return origin.Origin{}, at(field+".host", errors.New("use a lowercase DNS name"))
	}
	address, err := netip.ParseAddrPort(o.Address)
	if err != nil {
		return origin.Origin{}, at(
			field+".address", errors.New("use an IP address and port, because the gateway never looks names up"))
	}
	if err := checkAddress(address.Addr(), rehearsal); err != nil {
		return origin.Origin{}, at(field+".address", err)
	}
	roots, err := readRoots(o.Authority)
	if err != nil {
		return origin.Origin{}, at(field+".authority", err)
	}
	if len(o.Images) == 0 || len(o.Images) > maxImages {
		return origin.Origin{}, at(field+".images", fmt.Errorf("list between 1 and %d images", maxImages))
	}
	images := make([]origin.Image, 0, len(o.Images))
	seen := map[string]bool{}
	for index, image := range o.Images {
		field := fmt.Sprintf("%s.images[%d]", field, index)
		if !pathShape.MatchString(image.Path) || seen[image.Path] || strings.Contains(image.Path, "..") {
			return origin.Origin{}, at(field+".path", errors.New("use a plain path that no other image has"))
		}
		if image.Token != "" && !tokenShape.MatchString(image.Token) {
			return origin.Origin{}, at(field+".token", errors.New("use up to 32 letters, digits, hyphens and underscores"))
		}
		seen[image.Path] = true
		images = append(images, origin.Image{Path: image.Path, Token: image.Token})
	}
	return origin.Origin{Host: o.Host, Address: address, Roots: roots, Images: images}, nil
}

// Special-purpose ranges that netip has no name for, from the IANA IPv4 and IPv6 registries.
var special = func() []netip.Prefix {
	ranges := []string{
		"0.0.0.0/8", "100.64.0.0/10", "192.0.0.0/24", "192.0.2.0/24", "192.31.196.0/24", "192.52.193.0/24",
		"192.88.99.0/24", "192.175.48.0/24", "198.18.0.0/15", "198.51.100.0/24", "203.0.113.0/24", "240.0.0.0/4",
		"168.63.129.16/32",
	}
	prefixes := make([]netip.Prefix, len(ranges))
	for index, value := range ranges {
		prefixes[index] = netip.MustParsePrefix(value)
	}
	return prefixes
}()

var (
	globalIPv6  = netip.MustParsePrefix("2000::/3")
	specialIPv6 = []netip.Prefix{
		netip.MustParsePrefix("2001::/23"), netip.MustParsePrefix("2001:db8::/32"),
		netip.MustParsePrefix("2002::/16"), netip.MustParsePrefix("2620:4f:8000::/48"),
		netip.MustParsePrefix("3fff::/20"),
	}
)

func checkAddress(address netip.Addr, rehearsal bool) error {
	local := address.IsLoopback() || address.IsPrivate()
	if rehearsal {
		if !local {
			return errors.New("a rehearsal may only use loopback or private addresses")
		}
		return nil
	}
	within := func(prefixes []netip.Prefix) bool {
		for _, prefix := range prefixes {
			if prefix.Contains(address) {
				return true
			}
		}
		return false
	}
	public := address.IsGlobalUnicast() && !local && address.Zone() == "" && !address.Is4In6()
	if address.Is4() {
		public = public && !within(special)
	} else {
		public = public && globalIPv6.Contains(address) && !within(specialIPv6)
	}
	if !public {
		return errors.New("use the public address of a test host you control")
	}
	return nil
}

// Export is the file the Mac preview reads with --relay.
type Export struct {
	Relay            string `json:"relay"`
	KeyConfiguration []byte `json:"keyConfiguration"`
}

// checkRelay refuses any address the preview wouldn't load, so it's never looser than RelayConfiguration in the
// lab's PreviewRelay.swift.
func checkRelay(address string) error {
	refused := errors.New("export needs -relay with a valid HTTPS address that has no credentials or fragment. " +
		"Only 127.0.0.1 and [::1] may use HTTP")
	parsed, err := url.Parse(address)
	if err != nil || !relayShape.MatchString(address) {
		return refused
	}
	host := parsed.Hostname()
	local := host == "127.0.0.1" || host == "::1"
	port, badPort := strconv.ParseUint(cmp.Or(parsed.Port(), "443"), 10, 16)
	_, badQuery := url.PathUnescape(parsed.RawQuery) // Parse only checks the path's escapes.
	if host == "" || parsed.Scheme == "http" && !local || badPort != nil || port == 0 || badQuery != nil {
		return refused
	}
	return nil
}

func (e Export) encoded() ([]byte, error) {
	var buffer bytes.Buffer
	encoder := json.NewEncoder(&buffer)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", "  ")
	err := encoder.Encode(e)
	return buffer.Bytes(), err
}
