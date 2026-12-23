package starkwg

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"math/big"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/curve25519"
	"golang.org/x/crypto/ssh"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

func keypair(t *testing.T) (priv, pub []byte) {
	priv = make([]byte, 32)
	rand.Read(priv)
	priv[0] &= 248
	priv[31] = (priv[31] & 127) | 64
	pub, err := curve25519.X25519(priv, curve25519.Basepoint)
	if err != nil {
		t.Fatal(err)
	}
	return
}

// A fake "home": a WireGuard server at 10.6.0.1 with a router SSH server and a PC agent (HTTPS) behind it.
func TestThroughTunnel(t *testing.T) {
	sPriv, sPub := keypair(t)
	cPriv, cPub := keypair(t)

	tdev, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.6.0.1")}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	srv := device.NewDevice(tdev, conn.NewDefaultBind(), device.NewLogger(device.LogLevelError, "srv "))
	defer srv.Close()
	port := 51820 + time.Now().Nanosecond()%1000
	if err := srv.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.6.0.2/32\n",
		hex.EncodeToString(sPriv), port, hex.EncodeToString(cPub))); err != nil {
		t.Fatal(err)
	}
	srv.Up()

	// router SSH
	got := make(chan string, 1)
	_, hostKey, _ := ed25519.GenerateKey(rand.Reader)
	signer, _ := ssh.NewSignerFromKey(hostKey)
	scfg := &ssh.ServerConfig{PasswordCallback: func(c ssh.ConnMetadata, p []byte) (*ssh.Permissions, error) {
		if c.User() == "admin" && string(p) == "pw" {
			return nil, nil
		}
		return nil, fmt.Errorf("denied")
	}}
	scfg.AddHostKey(signer)
	ln, err := tnet.ListenTCP(&net.TCPAddr{IP: net.ParseIP("10.6.0.1"), Port: 22})
	if err != nil {
		t.Fatal(err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				_, chans, reqs, err := ssh.NewServerConn(c, scfg)
				if err != nil {
					return
				}
				go ssh.DiscardRequests(reqs)
				for nc := range chans {
					ch, rq, _ := nc.Accept()
					go func() {
						for r := range rq {
							if r.Type == "exec" {
								got <- string(r.Payload[4:])
								r.Reply(true, nil)
								ch.SendRequest("exit-status", false, []byte{0, 0, 0, 0})
								ch.Close()
							}
						}
					}()
				}
			}(c)
		}
	}()

	// PC agent over HTTPS with a self-signed certificate
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour)}
	der, _ := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	sum := sha256.Sum256(der)
	pin := hex.EncodeToString(sum[:])
	hln, err := tnet.ListenTCP(&net.TCPAddr{IP: net.ParseIP("10.6.0.1"), Port: 8765})
	if err != nil {
		t.Fatal(err)
	}
	tl := tls.NewListener(hln, &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}})
	go http.Serve(tl, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer tok" {
			w.WriteHeader(401)
			return
		}
		fmt.Fprint(w, `{"name":"PC"}`)
	}))

	conf := fmt.Sprintf(`[Interface]
PrivateKey = %s
Address = 10.6.0.2/32
DNS = 192.168.50.1

[Peer]
PublicKey = %s
AllowedIPs = 10.6.0.0/24
Endpoint = 127.0.0.1:%d
PersistentKeepalive = 25
`, base64.StdEncoding.EncodeToString(cPriv), base64.StdEncoding.EncodeToString(sPub), port)

	if _, err := SSH(conf, "10.6.0.1", 22, "admin", "pw", "ether-wake -b -i br0 74:56:3C:E3:E7:81", 10); err != nil {
		t.Fatal("ssh:", err)
	}
	if c := <-got; c != "ether-wake -b -i br0 74:56:3C:E3:E7:81" {
		t.Fatal("wrong command:", c)
	}
	if _, err := SSH(conf, "10.6.0.1", 22, "admin", "bad", "x", 10); err == nil || !strings.Contains(err.Error(), "từ chối") {
		t.Fatal("expected auth error, got", err)
	}
	out, err := HTTPS(conf, "GET", "https://10.6.0.1:8765/api/status", "tok", pin, "", 10)
	if err != nil || !strings.HasPrefix(out, "200\n") || !strings.Contains(out, "PC") {
		t.Fatal("https:", out, err)
	}
	if _, err := HTTPS(conf, "GET", "https://10.6.0.1:8765/api/status", "tok", strings.Repeat("0", 64), "", 10); err == nil {
		t.Fatal("expected pin mismatch")
	}
	Close()
}

func TestParseConf(t *testing.T) {
	if _, err := parseConf("[Interface]\nAddress=10.6.0.2/32\n"); err == nil {
		t.Fatal("expected error")
	}
}

// A tunnel that gets no answer must not be kept: its endpoint may be an old home IP.
func TestDeadTunnelIsDropped(t *testing.T) {
	key := base64.StdEncoding.EncodeToString([]byte("0123456789abcdef0123456789abcdef"))
	conf := "[Interface]\nPrivateKey=" + key + "\nAddress=10.6.0.2/32\n[Peer]\nPublicKey=" + key + "\nAllowedIPs=10.6.0.0/24\nEndpoint=127.0.0.1:9\n"
	if err := Probe(conf, "10.6.0.1:22", 1); err == nil {
		t.Fatal("expected a timeout")
	}
	mu.Lock()
	defer mu.Unlock()
	if cur != nil {
		t.Fatal("dead tunnel kept")
	}
}
