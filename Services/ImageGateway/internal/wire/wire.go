// Package wire speaks the exact Oblivious HTTP profile that Delight's reader uses.
//
// RFC 9458 sealing comes from twoway and RFC 9292 framing from bhttp. This package picks the
// profile: one ciphersuite, fixed request length, four reply lengths and one canonical request.
package wire

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/cloudflare/circl/hpke"
	"github.com/openpcc/bhttp"
	"github.com/openpcc/twoway"
	"github.com/quic-go/quic-go/quicvarint"
)

const (
	RequestType  = "message/ohttp-req"
	ResponseType = "message/ohttp-res"

	// SealedRequestBytes is a 7-byte header, a 32-byte key, 4,096 padded bytes and a 16-byte tag.
	SealedRequestBytes = 4_151

	CoverAuthority = "cover.invalid"
	CoverPath      = "/"

	headerBytes        = 7
	encapsulatedBytes  = 32
	paddedRequestBytes = 4_096
	responseOverhead   = 32
)

var (
	requestLabel  = []byte("message/bhttp request")
	responseLabel = []byte("message/bhttp response")
	buckets       = [...]int{65_536, 262_144, 1_048_576, 4_194_304}

	// ErrUnreadable covers every request this gateway can't open. Callers must not say why.
	ErrUnreadable = errors.New("the sealed request can't be opened")
	errTooLarge   = errors.New("the reply doesn't fit the largest size")
)

const (
	kemID  = hpke.KEM_X25519_HKDF_SHA256
	kdfID  = hpke.KDF_HKDF_SHA256
	aeadID = hpke.AEAD_AES128GCM
)

// SealedReplyBytes lists the only reply lengths a reader accepts.
func SealedReplyBytes() []int {
	sizes := make([]int, len(buckets))
	for index, bucket := range buckets {
		sizes[index] = bucket + responseOverhead
	}
	return sizes
}

// NewPrivateKey returns a fresh X25519 private key.
func NewPrivateKey() ([]byte, error) {
	_, private, err := kemID.Scheme().GenerateKeyPair()
	if err != nil {
		return nil, err
	}
	return private.MarshalBinary()
}

// Key opens requests sealed to one RFC 9458 key configuration.
type Key struct {
	id       byte
	public   []byte
	receiver *twoway.RequestReceiver
}

// LoadKey prepares a private key for use.
func LoadKey(id byte, private []byte) (*Key, error) {
	secret, err := kemID.Scheme().UnmarshalBinaryPrivateKey(private)
	if err != nil {
		return nil, errors.New("the private key isn't a valid X25519 key")
	}
	public, err := secret.Public().MarshalBinary()
	if err != nil {
		return nil, err
	}
	receiver, err := twoway.NewRequestReceiver(hpke.NewSuite(kemID, kdfID, aeadID), id, secret, nil)
	if err != nil {
		return nil, err
	}
	return &Key{id: id, public: public, receiver: receiver}, nil
}

// ID is the RFC 9458 key identifier.
func (k *Key) ID() byte { return k.id }

// Configuration is the RFC 9458 section 3.1 encoding. It holds only public values.
func (k *Key) Configuration() []byte {
	encoded := []byte{k.id}
	encoded = binary.BigEndian.AppendUint16(encoded, uint16(kemID))
	encoded = append(encoded, k.public...)
	encoded = binary.BigEndian.AppendUint16(encoded, 4)
	encoded = binary.BigEndian.AppendUint16(encoded, uint16(kdfID))
	return binary.BigEndian.AppendUint16(encoded, uint16(aeadID))
}

// Opener holds the keys a gateway currently accepts.
type Opener map[byte]*Key

// NewOpener rejects two keys that share an identifier.
func NewOpener(keys []*Key) (Opener, error) {
	opener := make(Opener, len(keys))
	for _, key := range keys {
		if opener[key.id] != nil {
			return nil, fmt.Errorf("two keys use identifier %d", key.id)
		}
		opener[key.id] = key
	}
	return opener, nil
}

// Request is an opened request. Only a well-formed one has an authority, path and date.
type Request struct {
	WellFormed bool
	Authority  string
	Path       string
	Date       time.Time

	encapsulated []byte
	opener       *twoway.RequestOpener
}

// Open decrypts one sealed request.
func (o Opener) Open(sealed []byte) (*Request, error) {
	if len(sealed) != SealedRequestBytes {
		return nil, ErrUnreadable
	}
	key := o[sealed[0]]
	if key == nil {
		return nil, ErrUnreadable
	}
	opener, err := key.receiver.NewRequestOpener(bytes.NewReader(sealed), requestLabel)
	if err != nil {
		return nil, ErrUnreadable
	}
	plaintext, err := io.ReadAll(opener)
	if err != nil {
		return nil, ErrUnreadable
	}
	request := parse(plaintext)
	request.encapsulated = bytes.Clone(sealed[headerBytes : headerBytes+encapsulatedBytes])
	request.opener = opener
	return request, nil
}

// Encapsulated is the request's one-time public key. HPKE binds its exact bytes, so it names the request.
func (r *Request) Encapsulated() []byte { return r.encapsulated }

// IsCover reports a dummy request that must not cause any fetch.
func (r *Request) IsCover() bool { return r.Authority == CoverAuthority && r.Path == CoverPath }

func parse(plaintext []byte) *Request {
	var head *bhttp.Request
	decoder := bhttp.RequestDecoder{
		MapFunc: func(_ context.Context, decoded *bhttp.Request) (*http.Request, error) {
			head = decoded
			return &http.Request{}, nil
		},
	}
	if _, err := decoder.DecodeRequest(context.Background(), bytes.NewReader(plaintext)); err != nil {
		return &Request{}
	}
	authority, path := string(head.ControlData.Authority), string(head.ControlData.Path)
	date, ok := parseMinute(head.Header.Get("Date"))
	if !ok {
		return &Request{}
	}
	// Comparing every byte leaves no room for a second reading of the same request.
	expected, err := Canonical(authority, path, date)
	if err != nil || !bytes.Equal(expected, plaintext) {
		return &Request{}
	}
	return &Request{WellFormed: true, Authority: authority, Path: path, Date: date}
}

func parseMinute(value string) (time.Time, bool) {
	date, err := time.Parse(http.TimeFormat, value)
	return date, err == nil && date.Second() == 0 && date.Format(http.TimeFormat) == value
}

// Canonical is the one plaintext a reader writes for a request: indeterminate-length binary HTTP,
// two header fields and zero padding.
func Canonical(authority, path string, date time.Time) ([]byte, error) {
	minute := date.UTC().Truncate(time.Minute).Format(http.TimeFormat)
	const indeterminateRequest, end = 2, 0
	message := append(make([]byte, 0, paddedRequestBytes), indeterminateRequest)
	for _, field := range []string{"GET", "https", authority, path, "host", authority, "date", minute} {
		message = append(appendLength(message, len(field)), field...)
	}
	message = append(message, end, end)
	if len(message) > paddedRequestBytes {
		return nil, errTooLarge
	}
	return message[:paddedRequestBytes], nil
}

// lengthBytes is how many bytes the reader spends on a length. Its pinned library,
// swift-nio-oblivious-http 0.9.2, moves up a size one value early: 63 takes two bytes and 16,383 takes
// four. RFC 9000 section 16 allows longer forms, so any decoder reads them. Both sides compare whole
// messages byte for byte, though, so this gateway has to pick the same form. The hashes in
// testdata/wire.json fail in Swift if an update to that library changes it.
func lengthBytes(length int) int { return quicvarint.Len(uint64(length) + 1) }

func appendLength(message []byte, length int) []byte {
	return quicvarint.AppendWithLen(message, uint64(length), lengthBytes(length))
}

// Seal encrypts a reply and pads it to the smallest size that holds it.
func (r *Request) Seal(status int, body []byte) ([]byte, error) {
	bucket, err := bucketFor(body)
	if err != nil {
		return nil, err
	}
	message, err := encode(status, body, bucket)
	if err != nil {
		return nil, err
	}
	// The encoder always ends with an empty trailer section. RFC 9292 section 3.8 lets a sender leave
	// it out, which matters only when the rest already fills the bucket.
	sealer, err := r.opener.NewResponseSealer(io.LimitReader(message, int64(bucket)), responseLabel)
	if err != nil {
		return nil, err
	}
	if size, known := sealer.Len(); !known || size != bucket+responseOverhead {
		return nil, fmt.Errorf("sealed %d bytes instead of %d", size, bucket+responseOverhead)
	}
	sealed := make([]byte, bucket+responseOverhead)
	if _, err := io.ReadFull(sealer, sealed); err != nil {
		return nil, err
	}
	return sealed, nil
}

// replyHead is a reply's frame, two-byte status and the end of its empty header section.
const replyHead = 1 + 2 + 1

// encode frames a reply with bhttp, then swaps the body's length for the reader's form of it.
func encode(status int, body []byte, bucket int) (io.Reader, error) {
	encoder := bhttp.ResponseEncoder{
		PadToMultipleOf:    uint64(bucket),
		MaxEncodedChunkLen: len(body) + 8, // One chunk, as the reader's canonical check expects.
		MapFunc: func(*http.Response) (*bhttp.Response, error) {
			reply := &bhttp.Response{FinalStatusCode: status}
			if len(body) > 0 {
				reply.Body = bytes.NewReader(body)
			}
			return reply, nil
		},
	}
	message, err := encoder.EncodeResponse(nil)
	if err != nil || len(body) == 0 {
		return message, err
	}
	start := make([]byte, replyHead+quicvarint.Len(uint64(len(body))))
	if _, err := io.ReadFull(message, start); err != nil {
		return nil, err
	}
	return io.MultiReader(bytes.NewReader(appendLength(start[:replyHead], len(body))), message), nil
}

func bucketFor(body []byte) (int, error) {
	const contentEnd = 1
	size := replyHead + contentEnd + len(body)
	if len(body) > 0 {
		size += lengthBytes(len(body))
	}
	for _, bucket := range buckets {
		if size <= bucket {
			return bucket, nil
		}
	}
	return 0, errTooLarge
}
