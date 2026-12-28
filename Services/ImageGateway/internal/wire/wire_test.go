package wire

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/cloudflare/circl/hpke"
	"github.com/openpcc/twoway"
	"github.com/quic-go/quic-go/quicvarint"
)

type fixture struct {
	Requests []struct {
		Authority, Path string
		SHA256          []byte
		Date            int64
	}
	Replies []struct {
		Status, Bytes, Length int
		SHA256                []byte
	}
}

func readFixture(t *testing.T) fixture {
	t.Helper()
	encoded, err := os.ReadFile("../../testdata/wire.json")
	if err != nil {
		t.Fatal(err)
	}
	var loaded fixture
	if err := json.Unmarshal(encoded, &loaded); err != nil {
		t.Fatal(err)
	}
	return loaded
}

func digest(data []byte) []byte {
	sum := sha256.Sum256(data)
	return sum[:]
}

func pattern(size int) []byte {
	body := make([]byte, size)
	for index := range body {
		body[index] = byte(index * 31)
	}
	return body
}

func newKey(t testing.TB, id byte) *Key {
	t.Helper()
	private, err := NewPrivateKey()
	if err != nil {
		t.Fatal(err)
	}
	key, err := LoadKey(id, private)
	if err != nil {
		t.Fatal(err)
	}
	return key
}

func opener(t testing.TB, keys ...*Key) Opener {
	t.Helper()
	opener, err := NewOpener(keys)
	if err != nil {
		t.Fatal(err)
	}
	return opener
}

func seal(t testing.TB, key *Key, plaintext []byte) ([]byte, *twoway.RequestSealer) {
	t.Helper()
	public, err := kemID.Scheme().UnmarshalBinaryPublicKey(key.public)
	if err != nil {
		t.Fatal(err)
	}
	sender, err := twoway.NewRequestSender(hpke.NewSuite(kemID, kdfID, aeadID), key.id, public, nil)
	if err != nil {
		t.Fatal(err)
	}
	sealer, err := sender.NewRequestSealer(bytes.NewReader(plaintext), requestLabel)
	if err != nil {
		t.Fatal(err)
	}
	sealed, err := io.ReadAll(sealer)
	if err != nil {
		t.Fatal(err)
	}
	return sealed, sealer
}

func canonical(t testing.TB, authority, path string, date time.Time) []byte {
	t.Helper()
	message, err := Canonical(authority, path, date)
	if err != nil {
		t.Fatal(err)
	}
	return message
}

func TestRequestsMatchTheSwiftClient(t *testing.T) {
	for _, item := range readFixture(t).Requests {
		message := canonical(t, item.Authority, item.Path, time.Unix(item.Date, 0))
		if !bytes.Equal(digest(message), item.SHA256) {
			t.Errorf("%s%s differs from the Swift client", item.Authority, item.Path)
		}
	}
}

func TestRepliesMatchTheSwiftClient(t *testing.T) {
	key := newKey(t, 1)
	for _, item := range readFixture(t).Replies {
		sealed, client := seal(t, key, canonical(t, "images.example", "/a.png", time.Now()))
		request, err := opener(t, key).Open(sealed)
		if err != nil {
			t.Fatal(err)
		}
		reply, err := request.Seal(item.Status, pattern(item.Bytes))
		if err != nil {
			t.Fatal(err)
		}
		if len(reply) != item.Length+responseOverhead {
			t.Errorf("%d bytes sealed to %d", item.Bytes, len(reply))
		}
		opened, err := client.NewResponseOpener(bytes.NewReader(reply), responseLabel)
		if err != nil {
			t.Fatal(err)
		}
		message, err := io.ReadAll(opened)
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(digest(message), item.SHA256) {
			t.Errorf("status %d with %d bytes differs from what the Swift client accepts", item.Status, item.Bytes)
		}
	}
}

// The fixture has to reach both sides of each length where the two languages' libraries differ.
func TestTheFixtureCoversEveryLengthBoundary(t *testing.T) {
	loaded := readFixture(t)
	authorities, paths, bodies := map[int]bool{}, map[int]bool{}, map[int]bool{}
	for _, item := range loaded.Requests {
		authorities[len(item.Authority)], paths[len(item.Path)] = true, true
	}
	for _, item := range loaded.Replies {
		bodies[item.Bytes] = true
	}
	for _, length := range []int{62, 63, 64} {
		if !authorities[length] || !paths[length] || !bodies[length] {
			t.Errorf("no fixture for %d bytes", length)
		}
	}
	for _, length := range []int{16_382, 16_383, 16_384} {
		if !bodies[length] {
			t.Errorf("no fixture for a reply of %d bytes", length)
		}
	}
}

func TestLengthsTakeTheReadersNumberOfBytes(t *testing.T) {
	for _, test := range []struct {
		length  int
		encoded string
	}{
		{0, "00"}, {1, "01"}, {62, "3e"}, {63, "403f"}, {64, "4040"},
		{16_382, "7ffe"}, {16_383, "80003fff"}, {16_384, "80004000"}, {4_194_304, "80400000"},
	} {
		encoded := appendLength(nil, test.length)
		if !bytes.Equal(encoded, decode(t, test.encoded)) || len(encoded) != lengthBytes(test.length) {
			t.Errorf("%d became %x", test.length, encoded)
		}
		// Any QUIC decoder reads the same value, whichever size it has.
		if value, read, err := quicvarint.Parse(encoded); err != nil || value != uint64(test.length) || read != len(encoded) {
			t.Errorf("%x decoded to %d: %v", encoded, value, err)
		}
	}
}

func TestOnlyTheReadersFormOfABoundaryLengthIsAccepted(t *testing.T) {
	key := newKey(t, 1)
	date := time.Date(2026, 12, 24, 15, 0, 0, 0, time.UTC)
	for _, length := range []int{62, 63, 64} {
		name := strings.Repeat("a", length-8) + ".example"
		path := "/" + strings.Repeat("b", length-1)
		message := canonical(t, name, path, date)
		sealed, _ := seal(t, key, message)
		request, err := opener(t, key).Open(sealed)
		if err != nil || !request.WellFormed || request.Authority != name || request.Path != path {
			t.Errorf("a request with %d-byte names didn't open: %v", length, err)
		}
		// The other valid encoding of the same length is a second spelling of the request, so it's refused.
		usual := appendLength(nil, length)
		other := quicvarint.Append(nil, uint64(length))
		if bytes.Equal(usual, other) {
			other = quicvarint.AppendWithLen(nil, uint64(length), 2*len(usual))
		}
		altered := bytes.Replace(message, append(usual, path...), append(other, path...), 1)
		altered = append(altered, 0, 0)[:paddedRequestBytes]
		if bytes.Equal(altered, message) {
			t.Fatalf("the %d-byte path wasn't found", length)
		}
		sealed, _ = seal(t, key, altered)
		if request, err := opener(t, key).Open(sealed); err != nil || request.WellFormed {
			t.Errorf("%d bytes had two accepted encodings, or didn't open: %v", length, err)
		}
	}
}

func TestReadsThePublishedExampleFromRFC9458(t *testing.T) {
	// Appendix A publishes this private key. It protects nothing.
	private := decode(t, "3c168975674b2fa8e465970b79c8dcf09f1c741626480bd4c6162fc5b6a98e1a")
	key, err := LoadKey(1, private)
	if err != nil {
		t.Fatal(err)
	}
	// Appendix A lists a second algorithm, so compare the parts both configurations share.
	public := decode(t, "01002031e1f05a740102115220e9af918f738674aec95f54db6e04eb705aae8e798155")
	if configuration := key.Configuration(); !bytes.Equal(configuration[:35], public) ||
		!bytes.Equal(configuration[35:], decode(t, "000400010001")) {
		t.Errorf("unexpected key configuration %x", configuration)
	}
	sealed := decode(t, "010020000100014b28f881333e7c164ffc499ad9796f877f4e1051ee6d31bad19dec96c208b4726374e469135906992e"+
		"1268c594d2a10c695d858c40a026e7965e7d86b83dd440b2c0185204b4d63525")
	if _, err := opener(t, key).Open(sealed); err == nil {
		t.Error("a request of another length must not open")
	}
	request, err := key.receiver.NewRequestOpener(bytes.NewReader(sealed), requestLabel)
	if err != nil {
		t.Fatal(err)
	}
	plaintext, err := io.ReadAll(request)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(plaintext, decode(t, "00034745540568747470730b6578616d706c652e636f6d012f")) {
		t.Errorf("unexpected plaintext %x", plaintext)
	}
}

func decode(t *testing.T, value string) []byte {
	t.Helper()
	data, err := hex.DecodeString(value)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestOpensOnlyAnUnalteredRequestForAKnownKey(t *testing.T) {
	key, next := newKey(t, 1), newKey(t, 2)
	both := opener(t, key, next)
	message := canonical(t, "images.example", "/a.png?c=1", time.Now())
	for _, current := range []*Key{key, next} {
		sealed, _ := seal(t, current, message)
		if len(sealed) != SealedRequestBytes {
			t.Fatalf("sealed %d bytes", len(sealed))
		}
		request, err := both.Open(sealed)
		if err != nil || !request.WellFormed || request.Path != "/a.png?c=1" {
			t.Fatalf("couldn't open a request for key %d", current.id)
		}
		// Flip one bit everywhere that matters, including the bit X25519 ignores in the one-time key. If that
		// one opened, a relay could disguise a repeat as a new request.
		for _, position := range []int{0, 2, 4, 6, 7, 38, 39, 2_000, SealedRequestBytes - 1} {
			altered := bytes.Clone(sealed)
			altered[position] ^= 0x80
			if _, err := both.Open(altered); err == nil {
				t.Errorf("a change at byte %d still opened", position)
			}
		}
		for _, wrong := range [][]byte{nil, sealed[:100], sealed[:len(sealed)-1], append(bytes.Clone(sealed), 0)} {
			if _, err := both.Open(wrong); err == nil {
				t.Errorf("%d bytes still opened", len(wrong))
			}
		}
	}
	if _, err := NewOpener([]*Key{key, newKey(t, 1)}); err == nil {
		t.Error("two keys must not share an identifier")
	}
	if _, err := LoadKey(1, []byte("short")); err == nil {
		t.Error("a malformed private key must not load")
	}
}

func TestAcceptsOnlyTheExactBytesAReaderWrites(t *testing.T) {
	key := newKey(t, 1)
	date := time.Date(2026, 12, 24, 15, 0, 0, 0, time.UTC)
	message := canonical(t, "images.example", "/a.png", date)
	swap := func(old, new string) []byte {
		if !bytes.Contains(message, []byte(old)) || len(old) != len(new) {
			t.Fatalf("can't swap %q", old)
		}
		return bytes.Replace(message, []byte(old), []byte(new), 1)
	}
	end := bytes.LastIndexByte(message, 'T') + 1
	extended := func(extra ...byte) []byte {
		altered := append(bytes.Clone(message[:end]), extra...)
		return append(altered, make([]byte, paddedRequestBytes-len(altered))...)
	}
	noise := make([]byte, paddedRequestBytes)
	for index := range noise {
		noise[index] = 0xff
	}
	altered := map[string][]byte{
		"method":          swap("GET", "PUT"),
		"scheme":          swap("https", "httpx"),
		"authority":       swap("images.example", "images.exampl3"),
		"seconds":         swap("15:00:00", "15:00:07"),
		"weekday":         swap("Thu,", "Fri,"),
		"header name":     swap("host", "hosT"),
		"known length":    append([]byte{0}, message[1:]...),
		"reply framing":   append([]byte{3}, message[1:]...),
		"padding":         append(bytes.Clone(message[:len(message)-1]), 1),
		"cookie":          extended(append([]byte("\x06cookie\x03a=b"), 0, 0)...),
		"body":            extended(append([]byte{0}, "\x04body\x00"...)...),
		"trailer":         extended(append([]byte{0, 0}, "\x01a\x01b\x00"...)...),
		"body, trailer":   extended(append([]byte{0}, "\x04body\x00\x01a\x01b\x00"...)...),
		"all zero":        make([]byte, paddedRequestBytes),
		"all ones":        noise,
		"no header end":   append(bytes.Clone(message[:end]), noise[end:]...),
		"overlong length": append([]byte{2, 0x40, 3}, message[2:paddedRequestBytes-1]...),
	}
	for name, plaintext := range altered {
		sealed, client := seal(t, key, plaintext)
		if len(sealed) != SealedRequestBytes {
			t.Fatalf("%s: wrong test length %d", name, len(sealed))
		}
		request, err := opener(t, key).Open(sealed)
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		if request.WellFormed || request.Authority != "" || request.Path != "" {
			t.Errorf("%s: accepted", name)
		}
		reply, err := request.Seal(http.StatusBadRequest, nil)
		if err != nil || len(reply) != buckets[0]+responseOverhead {
			t.Errorf("%s: the refusal wasn't a sealed reply of the usual size", name)
		}
		if _, err := client.NewResponseOpener(bytes.NewReader(reply), responseLabel); err != nil {
			t.Errorf("%s: %v", name, err)
		}
	}
}

func TestLongestRequestAndReply(t *testing.T) {
	date := time.Unix(0, 0)
	longest := 0
	for size := 3_900; size < paddedRequestBytes; size++ {
		if _, err := Canonical("a.example", "/"+string(bytes.Repeat([]byte("a"), size)), date); err == nil {
			longest = size
		}
	}
	key := newKey(t, 1)
	path := "/" + string(bytes.Repeat([]byte("a"), longest))
	sealed, _ := seal(t, key, canonical(t, "a.example", path, date))
	request, err := opener(t, key).Open(sealed)
	if err != nil || !request.WellFormed || request.Path != path {
		t.Fatalf("the longest path, %d bytes, didn't open", len(path))
	}
	largest := buckets[3] - 9 // Frame, status, two terminators and a four-byte length.
	reply, err := request.Seal(http.StatusOK, pattern(largest))
	if err != nil || len(reply) != buckets[3]+responseOverhead {
		t.Errorf("a reply that fills the largest size failed: %v", err)
	}
	if _, err := request.Seal(http.StatusOK, pattern(largest+1)); err == nil {
		t.Error("a reply one byte too long was sealed")
	}
}

func FuzzOpenedPlaintext(f *testing.F) {
	date := time.Date(2026, 12, 24, 15, 0, 0, 0, time.UTC)
	message, err := Canonical("images.example", "/a.png", date)
	if err != nil {
		f.Fatal(err)
	}
	f.Add(message)
	name := strings.Repeat("a", 55) + ".example"
	if message, err = Canonical(name, "/"+strings.Repeat("b", 62), date); err != nil {
		f.Fatal(err)
	}
	f.Add(message)
	f.Add([]byte{2, 3, 'G', 'E', 'T', 0, 0, 0, 0, 0})
	f.Add([]byte{0, 0, 0, 0, 0, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff})
	f.Fuzz(func(t *testing.T, plaintext []byte) {
		request := parse(plaintext)
		if !request.WellFormed {
			return
		}
		again, err := Canonical(request.Authority, request.Path, request.Date)
		if err != nil || !bytes.Equal(again, plaintext) {
			t.Error("accepted bytes that a reader wouldn't write")
		}
	})
}
