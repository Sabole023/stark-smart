package main

import "net"

type cpuTimes struct{ idle, kernel, user uint64 }

// cpuPercent between two samples. Kernel time includes idle time.
func cpuPercent(a, b cpuTimes) float64 {
	idle := float64(b.idle - a.idle)
	total := float64((b.kernel - a.kernel) + (b.user - a.user))
	if total <= 0 {
		return 0
	}
	p := (total - idle) / total * 100
	if p < 0 {
		p = 0
	}
	if p > 100 {
		p = 100
	}
	return p
}

type netIface struct {
	Index int
	Name  string
	MAC   net.HardwareAddr
	IPv4  net.IP
}

type ifCounters struct {
	Rx, Tx        uint64
	LinkSpeedBits uint64
}

// Responses of the warning message box (WTSSendMessage).
const (
	msgOK      = 1
	msgCancel  = 2
	msgTimeout = 32000
)
