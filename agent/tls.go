package main

import (
	"bufio"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/pem"
	"math/big"
	"net"
	"os"
	"path/filepath"
	"time"
)

func certPath() string { return filepath.Join(dataDir(), "tls.crt") }
func keyPath() string  { return filepath.Join(dataDir(), "tls.key") }

// loadOrCreateCert keeps a self-signed certificate for the agent. The phone pins its SHA-256,
// so no certificate authority is involved.
func loadOrCreateCert() (tls.Certificate, string, error) {
	if c, err := tls.LoadX509KeyPair(certPath(), keyPath()); err == nil {
		return c, certFingerprint(c), nil
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	serial, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	tpl := &x509.Certificate{
		SerialNumber:          serial,
		Subject:               pkix.Name{CommonName: "Stark Link Agent"},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().AddDate(30, 0, 0),
		KeyUsage:              x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IPAddresses:           []net.IP{net.ParseIP("127.0.0.1")},
	}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &key.PublicKey, key)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	kb, _ := x509.MarshalECPrivateKey(key)
	_ = os.MkdirAll(dataDir(), 0o755)
	if err := os.WriteFile(certPath(), pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o644); err != nil {
		return tls.Certificate{}, "", err
	}
	if err := os.WriteFile(keyPath(), pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: kb}), 0o600); err != nil {
		return tls.Certificate{}, "", err
	}
	c, err := tls.LoadX509KeyPair(certPath(), keyPath())
	return c, certFingerprint(c), err
}

func certFingerprint(c tls.Certificate) string {
	if len(c.Certificate) == 0 {
		return ""
	}
	sum := sha256.Sum256(c.Certificate[0])
	return hex.EncodeToString(sum[:])
}

// muxListener serves TLS and plain HTTP on the same port: TLS records start with 0x16.
// Plain HTTP is only used for a couple of loopback/compat endpoints (see guard).
// Sniffing happens in per-connection goroutines so a silent client can't stall Accept.
type muxListener struct {
	net.Listener
	cfg   *tls.Config
	ready chan net.Conn
	errc  chan error
}

type peekConn struct {
	net.Conn
	r *bufio.Reader
}

func (p *peekConn) Read(b []byte) (int, error) { return p.r.Read(b) }

func newMuxListener(l net.Listener, cfg *tls.Config) *muxListener {
	m := &muxListener{Listener: l, cfg: cfg, ready: make(chan net.Conn, 16), errc: make(chan error, 1)}
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				m.errc <- err
				return
			}
			go m.sniff(c)
		}
	}()
	return m
}

func (m *muxListener) sniff(c net.Conn) {
	_ = c.SetReadDeadline(time.Now().Add(10 * time.Second))
	br := bufio.NewReader(c)
	first, err := br.Peek(1)
	_ = c.SetReadDeadline(time.Time{})
	if err != nil {
		c.Close()
		return
	}
	pc := &peekConn{Conn: c, r: br}
	if first[0] == 0x16 {
		m.ready <- tls.Server(pc, m.cfg)
	} else {
		m.ready <- pc
	}
}

func (m *muxListener) Accept() (net.Conn, error) {
	select {
	case c := <-m.ready:
		return c, nil
	case err := <-m.errc:
		return nil, err
	}
}
