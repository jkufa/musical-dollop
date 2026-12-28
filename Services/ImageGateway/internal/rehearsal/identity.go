// Package rehearsal stands in for everything around the gateway: a managed relay, the test image
// hosts, their certificates and a reader. It ships with neither the gateway nor the app.
package rehearsal

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/pem"
	"math/big"
	"os"
	"time"

	"delight/imagegateway/internal/gateway"
)

// Authority signs throwaway certificates. Nothing adds it to a system trust store.
type Authority struct {
	certificate *x509.Certificate
	key         *ecdsa.PrivateKey
	encoded     []byte
}

// Identity is one certificate and its key.
type Identity struct {
	TLS tls.Certificate
	// Pin is the identity's public key in the form the gateway's configuration uses.
	Pin              string
	certificate, key []byte
}

// Purpose decides what an identity may do and how long it lasts.
type Purpose struct {
	Client  bool
	Names   []string
	Expired bool
}

// NewAuthority creates a certificate authority that lasts for one day.
func NewAuthority(name string) (*Authority, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	template := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: name + " (throwaway)"},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(24 * time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, key.Public(), key)
	if err != nil {
		return nil, err
	}
	certificate, err := x509.ParseCertificate(der)
	if err != nil {
		return nil, err
	}
	return &Authority{
		certificate: certificate, key: key,
		encoded: pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
	}, nil
}

// Pool trusts only this authority.
func (a *Authority) Pool() *x509.CertPool {
	pool := x509.NewCertPool()
	pool.AddCert(a.certificate)
	return pool
}

// Issue signs a certificate for a new key.
func (a *Authority) Issue(purpose Purpose) (Identity, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return Identity{}, err
	}
	serial, err := rand.Int(rand.Reader, big.NewInt(1<<62))
	if err != nil {
		return Identity{}, err
	}
	template := &x509.Certificate{
		SerialNumber: serial, Subject: pkix.Name{CommonName: "rehearsal"}, DNSNames: purpose.Names,
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(12 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	if purpose.Client {
		template.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth}
	}
	if purpose.Expired {
		template.NotAfter = time.Now().Add(-time.Minute)
	}
	der, err := x509.CreateCertificate(rand.Reader, template, a.certificate, key.Public(), a.key)
	if err != nil {
		return Identity{}, err
	}
	encodedKey, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return Identity{}, err
	}
	identity := Identity{
		certificate: pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
		key:         pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: encodedKey}),
	}
	identity.TLS, err = tls.X509KeyPair(identity.certificate, identity.key)
	if err != nil {
		return Identity{}, err
	}
	digest := gateway.KeyDigest(identity.TLS.Leaf)
	identity.Pin = "sha256/" + base64.StdEncoding.EncodeToString(digest[:])
	return identity, nil
}

func (i Identity) write(certificate, key string) error {
	if err := os.WriteFile(certificate, i.certificate, 0o600); err != nil {
		return err
	}
	return os.WriteFile(key, i.key, 0o600)
}
