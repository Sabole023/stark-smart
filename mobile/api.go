// Package starkwg is the network core of Stark Smart for iPhone and Mac:
// router SSH (to send Wake-on-LAN) and HTTPS to the PC agent, either directly or through
// a WireGuard tunnel that runs inside the app.
package starkwg

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"time"

	"golang.org/x/crypto/ssh"
)

func timeoutOf(sec int) time.Duration {
	if sec <= 0 {
		sec = 10
	}
	return time.Duration(sec) * time.Second
}

// SSH logs in to host:port with a password and runs cmd. conf = "" connects directly,
// otherwise through the in-app WireGuard tunnel described by conf. Returns the command output.
func SSH(conf, host string, port int, user, pass, cmd string, timeoutSec int) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeoutOf(timeoutSec))
	defer cancel()
	dial, err := dialer(ctx, conf)
	if err != nil {
		return "", err
	}
	addr := net.JoinHostPort(host, strconv.Itoa(port))
	c, err := dial(ctx, "tcp", addr)
	if err != nil {
		return "", friendly(err, conf != "")
	}
	defer c.Close()
	if dl, ok := ctx.Deadline(); ok {
		c.SetDeadline(dl)
	}
	cfg := &ssh.ClientConfig{
		User: user,
		Auth: []ssh.AuthMethod{
			ssh.Password(pass),
			ssh.KeyboardInteractive(func(_, _ string, qs []string, _ []bool) ([]string, error) {
				a := make([]string, len(qs))
				for i := range a {
					a[i] = pass
				}
				return a, nil
			}),
		},
		HostKeyCallback: ssh.InsecureIgnoreHostKey(), // home router on the LAN / inside the tunnel
		HostKeyAlgorithms: []string{ssh.KeyAlgoED25519, ssh.KeyAlgoECDSA256, ssh.KeyAlgoECDSA384,
			ssh.KeyAlgoRSASHA256, ssh.KeyAlgoRSASHA512, ssh.KeyAlgoRSA},
		Timeout: timeoutOf(timeoutSec),
	}
	cfg.KeyExchanges = []string{"curve25519-sha256", "curve25519-sha256@libssh.org", "ecdh-sha2-nistp256",
		"ecdh-sha2-nistp384", "diffie-hellman-group14-sha256", "diffie-hellman-group14-sha1"}
	sc, chans, reqs, err := ssh.NewClientConn(c, addr, cfg)
	if err != nil {
		if strings.Contains(err.Error(), "unable to authenticate") {
			return "", errors.New("router từ chối tên đăng nhập/mật khẩu")
		}
		return "", fmt.Errorf("SSH: %v", err)
	}
	client := ssh.NewClient(sc, chans, reqs)
	defer client.Close()
	sess, err := client.NewSession()
	if err != nil {
		return "", err
	}
	defer sess.Close()
	out, err := sess.CombinedOutput(cmd)
	if err != nil {
		var exit *ssh.ExitError
		if errors.As(err, &exit) {
			return "", fmt.Errorf("lệnh trên router báo lỗi: %s", strings.TrimSpace(string(out)))
		}
		var missing *ssh.ExitMissingError
		if !errors.As(err, &missing) { // dropbear sometimes closes without an exit status
			return "", err
		}
	}
	return string(out), nil
}

// HTTPS sends one request to the PC agent and returns "<status code>\n<body>".
// pin is the hex SHA-256 of the agent's certificate (the agent is self-signed).
func HTTPS(conf, method, url, token, pin, body string, timeoutSec int) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), timeoutOf(timeoutSec))
	defer cancel()
	dial, err := dialer(ctx, conf)
	if err != nil {
		return "", err
	}
	pin = strings.ToLower(pin)
	tr := &http.Transport{
		DialContext:       dial,
		DisableKeepAlives: true,
		TLSClientConfig: &tls.Config{
			InsecureSkipVerify: true, // checked by the pin below
			VerifyConnection: func(cs tls.ConnectionState) error {
				if len(cs.PeerCertificates) == 0 {
					return errors.New("PC không gửi chứng chỉ")
				}
				sum := sha256.Sum256(cs.PeerCertificates[0].Raw)
				if pin != "" && hex.EncodeToString(sum[:]) != pin {
					return errors.New("chứng chỉ của PC không khớp (ghép nối lại)")
				}
				return nil
			},
		},
	}
	var rd io.Reader
	if body != "" {
		rd = strings.NewReader(body)
	}
	req, err := http.NewRequestWithContext(ctx, method, url, rd)
	if err != nil {
		return "", err
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if body != "" {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := (&http.Client{Transport: tr}).Do(req)
	if err != nil {
		return "", friendly(err, conf != "")
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	return fmt.Sprintf("%d\n%s", resp.StatusCode, b), nil
}

// Probe opens (and closes) a TCP connection to addr ("host:port"), directly or through the tunnel.
// Used by "Thử kết nối": reaching the router proves the tunnel works.
func Probe(conf, addr string, timeoutSec int) error {
	ctx, cancel := context.WithTimeout(context.Background(), timeoutOf(timeoutSec))
	defer cancel()
	dial, err := dialer(ctx, conf)
	if err != nil {
		return err
	}
	c, err := dial(ctx, "tcp", addr)
	if err != nil {
		return friendly(err, conf != "")
	}
	c.Close()
	return nil
}

func friendly(err error, tunnel bool) error {
	if s := err.Error(); strings.Contains(s, "no route to host") || strings.Contains(s, "host is unreachable") {
		// the router answered for the home network: the address exists but the machine is off
		return errors.New("unreachable: máy đích không trả lời (đang tắt)")
	}
	if errors.Is(err, context.DeadlineExceeded) || strings.Contains(err.Error(), "timeout") {
		if tunnel {
			return errors.New("hết thời gian chờ qua WireGuard (router có đang bật WireGuard server? cấu hình còn đúng?)")
		}
		return errors.New("hết thời gian chờ")
	}
	return err
}
