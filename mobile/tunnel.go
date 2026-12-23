package starkwg

import (
	"context"
	"errors"
	"net"
	"strings"
	"sync"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

// A WireGuard tunnel that lives only inside this app (no system VPN, so no Apple VPN permission needed).
// It is kept for a short while so polling right after "Bật PC" doesn't redo the handshake.
type tunnel struct {
	conf string
	dev  *device.Device
	net  *netstack.Net
	last time.Time
}

var (
	mu  sync.Mutex
	cur *tunnel
)

const idleClose = 2 * time.Minute

func getTunnel(ctx context.Context, conf string) (*tunnel, error) {
	mu.Lock()
	defer mu.Unlock()
	if cur != nil && cur.conf == conf {
		cur.last = time.Now()
		return cur, nil
	}
	if cur != nil {
		cur.dev.Close()
		cur = nil
	}
	c, err := parseConf(conf)
	if err != nil {
		return nil, err
	}
	settings, err := c.uapi(ctx)
	if err != nil {
		return nil, err
	}
	tdev, tnet, err := netstack.CreateNetTUN(c.addresses, c.dns, c.mtu)
	if err != nil {
		return nil, err
	}
	dev := device.NewDevice(tdev, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	if err := dev.IpcSet(settings); err != nil {
		dev.Close()
		return nil, err
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, err
	}
	t := &tunnel{conf: conf, dev: dev, net: tnet, last: time.Now()}
	cur = t
	go reaper(t)
	return t, nil
}

func reaper(t *tunnel) {
	for {
		time.Sleep(15 * time.Second)
		mu.Lock()
		if cur != t {
			mu.Unlock()
			return
		}
		if time.Since(t.last) > idleClose {
			t.dev.Close()
			cur = nil
			mu.Unlock()
			return
		}
		mu.Unlock()
	}
}

// drop closes t if it is still the current tunnel.
func drop(t *tunnel) {
	mu.Lock()
	defer mu.Unlock()
	if cur == t {
		t.dev.Close()
		cur = nil
	}
}

func touch(t *tunnel) {
	mu.Lock()
	t.last = time.Now()
	mu.Unlock()
}

// dialer returns a dial function: straight through the device's own network when conf is empty,
// otherwise through the in-app tunnel.
func dialer(ctx context.Context, conf string) (func(ctx context.Context, network, addr string) (net.Conn, error), error) {
	if conf == "" {
		d := &net.Dialer{}
		return d.DialContext, nil
	}
	t, err := getTunnel(ctx, conf)
	if err != nil {
		return nil, err
	}
	return func(ctx context.Context, network, addr string) (net.Conn, error) {
		touch(t)
		c, err := t.net.DialContext(ctx, network, addr)
		if err != nil && (errors.Is(err, context.DeadlineExceeded) || strings.Contains(err.Error(), "timeout") || strings.Contains(err.Error(), "timed out")) {
			drop(t) // maybe the home IP changed: the next try looks the name up again
		}
		return c, err
	}, nil
}

// Close drops the in-app tunnel now.
func Close() {
	mu.Lock()
	defer mu.Unlock()
	if cur != nil {
		cur.dev.Close()
		cur = nil
	}
}
