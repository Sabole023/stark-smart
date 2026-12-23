package main

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Backup for a DDNS name that points to the wrong address (the ISP changed the home IP and the router did not notice).
// The PC looks up its real public IP, compares it with the DDNS name, and leaves the IP – encrypted with a key made
// from the pairing token – on an ntfy.sh topic that is also derived from the token. Only a paired app can find and read
// it; the address never appears in the log, in a notification or in the repo.

const (
	addrEvery   = 15 * time.Minute
	addrRepost  = 6 * time.Hour // ntfy keeps messages for 12 hours
	addrMsgSize = 4096
)

type homeAddress struct {
	mu       sync.Mutex
	ip       string
	posted   string
	postedAt time.Time
	bad      int    // checks in a row where the DDNS name was wrong
	warned   string // name+ip pair already reported
	ddnsOK   *bool
}

var homeAddr homeAddress

func addrMAC(token, label string) []byte {
	m := hmac.New(sha256.New, []byte(token))
	m.Write([]byte(label))
	return m.Sum(nil)
}

func addrTopic(token string) string {
	return "sl-" + hex.EncodeToString(addrMAC(token, "addr-topic"))[:40]
}

type addrMsg struct {
	IP string `json:"ip"`
	T  int64  `json:"t"`
}

func addrAEAD(token string) (cipher.AEAD, error) {
	b, err := aes.NewCipher(addrMAC(token, "addr-key"))
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(b)
}

// sealAddr returns base64(nonce | ciphertext | tag).
func sealAddr(token string, m addrMsg) (string, error) {
	g, err := addrAEAD(token)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, g.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}
	p, _ := json.Marshal(m)
	return base64.StdEncoding.EncodeToString(g.Seal(nonce, nonce, p, nil)), nil
}

func openAddr(token, s string) (addrMsg, error) {
	var m addrMsg
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return m, err
	}
	g, err := addrAEAD(token)
	if err != nil {
		return m, err
	}
	if len(b) < g.NonceSize() {
		return m, errors.New("too short")
	}
	p, err := g.Open(nil, b[:g.NonceSize()], b[g.NonceSize():], nil)
	if err != nil {
		return m, err
	}
	return m, json.Unmarshal(p, &m)
}

var cgnat = netip.MustParsePrefix("100.64.0.0/10")

// publicV4 returns the address if s is an IPv4 address that can be reached from the internet, else "".
func publicV4(s string) string {
	a, err := netip.ParseAddr(strings.TrimSpace(s))
	if err != nil || !a.Is4() || !a.IsGlobalUnicast() || a.IsPrivate() || cgnat.Contains(a) {
		return ""
	}
	return a.String()
}

var ipServices = []string{"https://api.ipify.org", "https://checkip.amazonaws.com", "https://ifconfig.me/ip"}

func lookupPublicIP() string {
	for _, u := range ipServices {
		resp, err := httpc.Get(u)
		if err != nil {
			continue
		}
		b, _ := io.ReadAll(io.LimitReader(resp.Body, 128))
		resp.Body.Close()
		if ip := publicV4(string(b)); resp.StatusCode == 200 && ip != "" {
			return ip
		}
	}
	return ""
}

var hostRe = regexp.MustCompile(`^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$`)

// ddnsName accepts "name.example.com", with or without ":port"; an IP address or anything odd gives "".
func ddnsName(s string) string {
	s = strings.TrimSpace(s)
	if h, _, err := net.SplitHostPort(s); err == nil {
		s = h
	}
	if len(s) > 253 || net.ParseIP(s) != nil || !hostRe.MatchString(s) {
		return ""
	}
	return strings.ToLower(s)
}

func (h *homeAddress) snapshot() (string, *bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.ip, h.ddnsOK
}

func (h *homeAddress) start() {
	go func() {
		time.Sleep(25 * time.Second) // let the network come up
		for {
			h.check()
			// Short ticks: after a sleep the next check comes within a minute instead of 15.
			for end := time.Now().Add(addrEvery).Round(0); time.Now().Round(0).Before(end); {
				time.Sleep(30 * time.Second)
			}
		}
	}()
}

func (h *homeAddress) check() {
	c, err := loadConfig()
	if err != nil || c.Token == "" {
		return
	}
	ip := lookupPublicIP()
	if ip == "" {
		return // no internet right now
	}
	h.mu.Lock()
	h.ip = ip
	need := h.posted != ip || time.Since(h.postedAt) > addrRepost
	h.mu.Unlock()
	if need {
		if s, err := sealAddr(c.Token, addrMsg{IP: ip, T: time.Now().Unix()}); err == nil && postAddr(addrTopic(c.Token), s) {
			h.mu.Lock()
			h.posted, h.postedAt = ip, time.Now()
			h.mu.Unlock()
		}
	}
	if c.DDNS != "" {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip4", c.DDNS)
		cancel()
		if err == nil && len(ips) > 0 {
			var got []string
			for _, a := range ips {
				got = append(got, a.Unmap().String())
			}
			if h.judge(c.DDNS, ip, got) {
				act("alert", "Tên miền %s đang trỏ sai IP nhà", c.DDNS)
				ntfyPublish("Tên miền nhà đang trỏ sai IP",
					"IP nhà đã đổi nhưng "+c.DDNS+" chưa cập nhật. App tự dùng đường dự phòng; nên vào router kiểm tra mục DDNS. (Bỏ qua nếu PC đang bật VPN.)", 4, "warning")
			}
		}
	}
}

// judge compares the DDNS answer with the real IP; true = tell the user (wrong twice in a row, once per name + IP).
func (h *homeAddress) judge(name, ip string, got []string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	ok := false
	for _, g := range got {
		ok = ok || g == ip
	}
	h.ddnsOK = &ok
	if ok {
		h.bad, h.warned = 0, ""
		return false
	}
	h.bad++
	if h.bad >= 2 && h.warned != name+ip {
		h.warned = name + ip
		return true
	}
	return false
}

func postAddr(topic, msg string) bool {
	b, _ := json.Marshal(map[string]any{"topic": topic, "message": msg, "priority": 1})
	resp, err := httpc.Post(ntfyBase, "application/json", bytes.NewReader(b))
	if err != nil {
		return false
	}
	resp.Body.Close()
	return resp.StatusCode < 300
}

// handleAddr: the app tells the PC which DDNS name it uses, so the PC can watch it.
func (s *server) handleAddr(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost {
		errJSON(w, 405, "POST")
		return
	}
	var body struct {
		DDNS string `json:"ddns"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, addrMsgSize)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	if n := ddnsName(body.DDNS); n != c.DDNS {
		c.DDNS = n
		if err := saveConfig(c); err != nil {
			errJSON(w, 500, err.Error())
			return
		}
		go homeAddr.check()
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}
