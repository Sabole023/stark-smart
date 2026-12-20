package starkwg

import (
	"bufio"
	"context"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"time"
)

// wgConf is the part of a WireGuard client file (.conf / QR text) we need.
type wgConf struct {
	privateKey   string // hex
	addresses    []netip.Addr
	dns          []netip.Addr
	mtu          int
	peerKey      string // hex
	presharedKey string // hex
	allowedIPs   []string
	endpoint     string // host:port as written
	keepalive    int
}

func keyHex(b64 string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(strings.TrimSpace(b64))
	if err != nil || len(b) != 32 {
		return "", errors.New("khoá WireGuard không hợp lệ")
	}
	return hex.EncodeToString(b), nil
}

func splitList(v string) []string {
	var out []string
	for _, p := range strings.Split(v, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func parseConf(text string) (*wgConf, error) {
	c := &wgConf{mtu: 1280}
	section := ""
	sc := bufio.NewScanner(strings.NewReader(text))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if i := strings.IndexAny(line, "#;"); i >= 0 {
			line = strings.TrimSpace(line[:i])
		}
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = strings.ToLower(strings.Trim(line, "[] "))
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		k = strings.ToLower(strings.TrimSpace(k))
		v = strings.TrimSpace(v)
		var err error
		switch section + "." + k {
		case "interface.privatekey":
			c.privateKey, err = keyHex(v)
		case "interface.address":
			for _, a := range splitList(v) {
				if p, e := netip.ParsePrefix(a); e == nil {
					c.addresses = append(c.addresses, p.Addr())
				} else if ad, e := netip.ParseAddr(a); e == nil {
					c.addresses = append(c.addresses, ad)
				}
			}
		case "interface.dns":
			for _, a := range splitList(v) {
				if ad, e := netip.ParseAddr(a); e == nil {
					c.dns = append(c.dns, ad)
				}
			}
		case "interface.mtu":
			if n, e := strconv.Atoi(v); e == nil && n >= 576 {
				c.mtu = n
			}
		case "peer.publickey":
			c.peerKey, err = keyHex(v)
		case "peer.presharedkey":
			c.presharedKey, err = keyHex(v)
		case "peer.allowedips":
			c.allowedIPs = append(c.allowedIPs, splitList(v)...)
		case "peer.endpoint":
			c.endpoint = v
		case "peer.persistentkeepalive":
			c.keepalive, _ = strconv.Atoi(v)
		}
		if err != nil {
			return nil, err
		}
	}
	switch {
	case c.privateKey == "":
		return nil, errors.New("cấu hình WireGuard thiếu PrivateKey")
	case len(c.addresses) == 0:
		return nil, errors.New("cấu hình WireGuard thiếu Address")
	case c.peerKey == "":
		return nil, errors.New("cấu hình WireGuard thiếu PublicKey của router")
	case c.endpoint == "":
		return nil, errors.New("cấu hình WireGuard thiếu Endpoint")
	}
	if len(c.allowedIPs) == 0 {
		c.allowedIPs = []string{"0.0.0.0/0"}
	}
	return c, nil
}

// uapi builds wireguard-go's settings text; the endpoint name is looked up here (UAPI needs an IP).
func (c *wgConf) uapi(ctx context.Context) (string, error) {
	host, port, err := net.SplitHostPort(c.endpoint)
	if err != nil {
		return "", fmt.Errorf("Endpoint không hợp lệ: %s", c.endpoint)
	}
	ip, err := netip.ParseAddr(host)
	if err != nil {
		ctx2, cancel := context.WithTimeout(ctx, 6*time.Second)
		defer cancel()
		ips, e := net.DefaultResolver.LookupNetIP(ctx2, "ip", host)
		if e != nil || len(ips) == 0 {
			return "", fmt.Errorf("không tìm được địa chỉ của %s (mạng có internet không?)", host)
		}
		ip = ips[0]
		for _, a := range ips {
			if a.Is4() {
				ip = a
				break
			}
		}
	}
	var b strings.Builder
	fmt.Fprintf(&b, "private_key=%s\nreplace_peers=true\npublic_key=%s\n", c.privateKey, c.peerKey)
	if c.presharedKey != "" {
		fmt.Fprintf(&b, "preshared_key=%s\n", c.presharedKey)
	}
	fmt.Fprintf(&b, "endpoint=%s\n", netip.AddrPortFrom(ip.Unmap(), mustPort(port)).String())
	ka := c.keepalive
	if ka == 0 {
		ka = 25
	}
	fmt.Fprintf(&b, "persistent_keepalive_interval=%d\nreplace_allowed_ips=true\n", ka)
	for _, a := range c.allowedIPs {
		fmt.Fprintf(&b, "allowed_ip=%s\n", a)
	}
	return b.String(), nil
}

func mustPort(p string) uint16 {
	n, _ := strconv.Atoi(p)
	return uint16(n)
}
