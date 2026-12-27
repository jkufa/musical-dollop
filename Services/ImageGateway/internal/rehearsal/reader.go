package rehearsal

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"time"

	"github.com/cloudflare/circl/hpke"
	"github.com/cloudflare/circl/kem"
	"github.com/openpcc/bhttp"
	"github.com/openpcc/twoway"

	"delight/imagegateway/internal/wire"
)

// Reader seals requests in Go, for the attacks that need many of them at once. The Mac preview's own
// client covers the ordinary path.
type Reader struct {
	sender *twoway.RequestSender
}

// Sealed is one request that's ready to send.
type Sealed struct {
	Body   []byte
	sealer *twoway.RequestSealer
}

// NewReader parses the RFC 9458 key configuration that the gateway exports.
func NewReader(configuration []byte) (*Reader, error) {
	if len(configuration) != 41 {
		return nil, errors.New("unexpected key configuration length")
	}
	var public kem.PublicKey
	public, err := hpke.KEM_X25519_HKDF_SHA256.Scheme().UnmarshalBinaryPublicKey(configuration[3:35])
	if err != nil {
		return nil, err
	}
	suite := hpke.NewSuite(hpke.KEM_X25519_HKDF_SHA256, hpke.KDF_HKDF_SHA256, hpke.AEAD_AES128GCM)
	sender, err := twoway.NewRequestSender(suite, configuration[0], public, nil)
	return &Reader{sender: sender}, err
}

// Seal writes the canonical request for an image.
func (r *Reader) Seal(authority, path string, date time.Time) (Sealed, error) {
	message, err := wire.Canonical(authority, path, date)
	if err != nil {
		return Sealed{}, err
	}
	return r.SealBytes(message)
}

// SealBytes seals any plaintext.
func (r *Reader) SealBytes(message []byte) (Sealed, error) {
	sealer, err := r.sender.NewRequestSealer(bytes.NewReader(message), []byte("message/bhttp request"))
	if err != nil {
		return Sealed{}, err
	}
	body, err := io.ReadAll(sealer)
	return Sealed{Body: body, sealer: sealer}, err
}

// Open decrypts the reply to this request.
func (s Sealed) Open(reply []byte) (int, []byte, error) {
	opened, err := s.sealer.NewResponseOpener(bytes.NewReader(reply), []byte("message/bhttp response"))
	if err != nil {
		return 0, nil, err
	}
	response, err := (&bhttp.ResponseDecoder{}).DecodeResponse(context.Background(), opened)
	if err != nil {
		return 0, nil, err
	}
	body, err := io.ReadAll(response.Body)
	if response.StatusCode == http.StatusOK && len(body) == 0 {
		return 0, nil, errors.New("an image reply was empty")
	}
	return response.StatusCode, body, err
}
