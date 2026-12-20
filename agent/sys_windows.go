//go:build windows

package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"os/exec"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	kernel32                 = syscall.NewLazyDLL("kernel32.dll")
	procGetSystemTimes       = kernel32.NewProc("GetSystemTimes")
	procGlobalMemoryStatusEx = kernel32.NewProc("GlobalMemoryStatusEx")
	procGetTickCount64       = kernel32.NewProc("GetTickCount64")
	procSetConsoleOutputCP   = kernel32.NewProc("SetConsoleOutputCP")

	iphlpapi        = syscall.NewLazyDLL("iphlpapi.dll")
	procGetIfEntry2 = iphlpapi.NewProc("GetIfEntry2")

	powrprof            = syscall.NewLazyDLL("powrprof.dll")
	procSetSuspendState = powrprof.NewProc("SetSuspendState")

	advapi32                  = syscall.NewLazyDLL("advapi32.dll")
	procLookupPrivilegeValueW = advapi32.NewProc("LookupPrivilegeValueW")
	procAdjustTokenPrivileges = advapi32.NewProc("AdjustTokenPrivileges")
)

func setConsoleUTF8() { procSetConsoleOutputCP.Call(65001) }

// hideWindow keeps child processes (netsh, wevtutil, shutdown...) from flashing a console.
func hideWindow(cmd *exec.Cmd) *exec.Cmd {
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000} // CREATE_NO_WINDOW
	return cmd
}

// ---------- uptime ----------

func uptime() time.Duration {
	r, _, _ := procGetTickCount64.Call()
	return time.Duration(r) * time.Millisecond
}

// ---------- CPU ----------

func ft(f syscall.Filetime) uint64 { return uint64(f.HighDateTime)<<32 | uint64(f.LowDateTime) }

func readCPU() (cpuTimes, error) {
	var idle, kern, user syscall.Filetime
	r, _, err := procGetSystemTimes.Call(uintptr(unsafe.Pointer(&idle)), uintptr(unsafe.Pointer(&kern)), uintptr(unsafe.Pointer(&user)))
	if r == 0 {
		return cpuTimes{}, err
	}
	return cpuTimes{ft(idle), ft(kern), ft(user)}, nil
}

// ---------- memory ----------

type memoryStatusEx struct {
	Length               uint32
	MemoryLoad           uint32
	TotalPhys            uint64
	AvailPhys            uint64
	TotalPageFile        uint64
	AvailPageFile        uint64
	TotalVirtual         uint64
	AvailVirtual         uint64
	AvailExtendedVirtual uint64
}

func readMemory() (total, used uint64, err error) {
	var m memoryStatusEx
	m.Length = uint32(unsafe.Sizeof(m))
	r, _, e := procGlobalMemoryStatusEx.Call(uintptr(unsafe.Pointer(&m)))
	if r == 0 {
		return 0, 0, e
	}
	return m.TotalPhys, m.TotalPhys - m.AvailPhys, nil
}

// ---------- network interface ----------

func isVirtualAdapter(name string) bool {
	n := strings.ToLower(name)
	for _, v := range []string{"virtualbox", "vethernet", "vmware", "hyper-v", "tailscale", "zerotier", "wireguard", "openvpn", "tap-", "bluetooth", "loopback", "radmin", "hamachi"} {
		if strings.Contains(n, v) {
			return true
		}
	}
	return false
}

// findLANInterface picks the wired interface that has an IPv4 address in the home LAN,
// falling back to any up, non-loopback interface with a private IPv4 address.
func findLANInterface() (*netIface, error) {
	ifs, err := net.Interfaces()
	if err != nil {
		return nil, err
	}
	_, home, _ := net.ParseCIDR("192.168.50.0/24")
	var fallback *netIface
	for _, it := range ifs {
		if it.Flags&net.FlagUp == 0 || it.Flags&net.FlagLoopback != 0 || len(it.HardwareAddr) != 6 {
			continue
		}
		if isVirtualAdapter(it.Name) {
			continue // VirtualBox / Hyper-V / VPN adapters can't wake the PC
		}
		addrs, _ := it.Addrs()
		for _, a := range addrs {
			ipn, ok := a.(*net.IPNet)
			if !ok || ipn.IP.To4() == nil {
				continue
			}
			c := &netIface{Index: it.Index, Name: it.Name, MAC: it.HardwareAddr, IPv4: ipn.IP.To4()}
			if home.Contains(ipn.IP) {
				return c, nil
			}
			if fallback == nil && ipn.IP.IsPrivate() {
				fallback = c
			}
		}
	}
	if fallback != nil {
		return fallback, nil
	}
	return nil, errors.New("không tìm thấy card mạng LAN")
}

// MIB_IF_ROW2 is 1352 bytes on x64. We only read a few fields at fixed offsets and
// verify the layout by comparing the MAC address to the one Go reports.
const (
	ifRow2Size       = 1352
	offIndex         = 8
	offPhysAddrLen   = 1056
	offPhysAddr      = 1060
	offRecvLinkSpeed = 1200
	offInOctets      = 1208
	offOutOctets     = 1280
)

var ifEntry2Broken bool

func readCounters(it *netIface) (ifCounters, error) {
	if !ifEntry2Broken {
		c, err := readCountersIfEntry2(it)
		if err == nil {
			return c, nil
		}
		logf("GetIfEntry2 không dùng được (%v), chuyển sang netsh", err)
		ifEntry2Broken = true
	}
	return readCountersNetsh(it)
}

func readCountersIfEntry2(it *netIface) (ifCounters, error) {
	if err := procGetIfEntry2.Find(); err != nil {
		return ifCounters{}, err
	}
	buf := make([]byte, ifRow2Size)
	binary.LittleEndian.PutUint32(buf[offIndex:], uint32(it.Index))
	r, _, _ := procGetIfEntry2.Call(uintptr(unsafe.Pointer(&buf[0])))
	if r != 0 {
		return ifCounters{}, fmt.Errorf("GetIfEntry2 lỗi %d", r)
	}
	if binary.LittleEndian.Uint32(buf[offPhysAddrLen:]) != 6 || !bytes.Equal(buf[offPhysAddr:offPhysAddr+6], it.MAC) {
		return ifCounters{}, errors.New("cấu trúc MIB_IF_ROW2 không khớp")
	}
	return ifCounters{
		Rx:            binary.LittleEndian.Uint64(buf[offInOctets:]),
		Tx:            binary.LittleEndian.Uint64(buf[offOutOctets:]),
		LinkSpeedBits: binary.LittleEndian.Uint64(buf[offRecvLinkSpeed:]),
	}, nil
}

var netshLine = regexp.MustCompile(`^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(.+?)\s*$`)

// netsh interface ipv4 show subinterfaces -> MTU MediaSenseState BytesIn BytesOut Interface
func readCountersNetsh(it *netIface) (ifCounters, error) {
	out, err := hideWindow(exec.Command("netsh", "interface", "ipv4", "show", "subinterfaces")).Output()
	if err != nil {
		return ifCounters{}, err
	}
	for _, line := range strings.Split(string(out), "\n") {
		m := netshLine.FindStringSubmatch(line)
		if m == nil || !strings.EqualFold(m[5], it.Name) {
			continue
		}
		rx, _ := strconv.ParseUint(m[3], 10, 64)
		tx, _ := strconv.ParseUint(m[4], 10, 64)
		return ifCounters{Rx: rx, Tx: tx}, nil
	}
	return ifCounters{}, errors.New("netsh không có dữ liệu cho " + it.Name)
}

// ---------- power ----------

const (
	tokenAdjustPrivileges = 0x0020
	tokenQuery            = 0x0008
	sePrivilegeEnabled    = 0x00000002
)

type luid struct {
	Low  uint32
	High int32
}
type tokenPrivileges struct {
	Count uint32
	Luid  luid
	Attr  uint32
}

func enableShutdownPrivilege() error {
	proc, err := syscall.GetCurrentProcess()
	if err != nil {
		return err
	}
	var tok syscall.Token
	if err := syscall.OpenProcessToken(proc, tokenAdjustPrivileges|tokenQuery, &tok); err != nil {
		return err
	}
	defer tok.Close()
	name, _ := syscall.UTF16PtrFromString("SeShutdownPrivilege")
	var tp tokenPrivileges
	tp.Count = 1
	tp.Attr = sePrivilegeEnabled
	r, _, e := procLookupPrivilegeValueW.Call(0, uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(&tp.Luid)))
	if r == 0 {
		return e
	}
	r, _, e = procAdjustTokenPrivileges.Call(uintptr(tok), 0, uintptr(unsafe.Pointer(&tp)), 0, 0, 0)
	if r == 0 {
		return e
	}
	return nil
}

func suspend(hibernate bool) error {
	_ = enableShutdownPrivilege()
	h := uintptr(0)
	if hibernate {
		h = 1
	}
	r, _, e := procSetSuspendState.Call(h, 0, 0)
	if r == 0 {
		return e
	}
	return nil
}

func doPower(action string) error {
	switch action {
	case "shutdown":
		return hideWindow(exec.Command("shutdown.exe", "/s", "/f", "/t", "0")).Run()
	case "restart":
		return hideWindow(exec.Command("shutdown.exe", "/r", "/f", "/t", "0")).Run()
	case "sleep":
		return suspend(false)
	case "hibernate":
		return suspend(true)
	}
	return fmt.Errorf("lệnh không hợp lệ: %s", action)
}
