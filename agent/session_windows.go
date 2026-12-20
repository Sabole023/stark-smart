//go:build windows

package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

var (
	procWTSQueryUserToken           = wtsapi32.NewProc("WTSQueryUserToken")
	procWTSQuerySessionInformationW = wtsapi32.NewProc("WTSQuerySessionInformationW")
	procWTSFreeMemory               = wtsapi32.NewProc("WTSFreeMemory")

	userenv                      = syscall.NewLazyDLL("userenv.dll")
	procCreateEnvironmentBlock   = userenv.NewProc("CreateEnvironmentBlock")
	procDestroyEnvironmentBlock  = userenv.NewProc("DestroyEnvironmentBlock")
	procGetUserProfileDirectoryW = userenv.NewProc("GetUserProfileDirectoryW")

	procCreateProcessAsUserW = advapi32.NewProc("CreateProcessAsUserW")
)

func activeSession() (uint32, bool) {
	sid, _, _ := procWTSGetActiveConsoleSessionId.Call()
	return uint32(sid), uint32(sid) != 0xFFFFFFFF
}

// consoleUser is the user signed in on the physical console ("" if nobody / lock screen before sign-in).
func consoleUser() string {
	sid, ok := activeSession()
	if !ok {
		return ""
	}
	var buf *uint16
	var n uint32
	r, _, _ := procWTSQuerySessionInformationW.Call(0, uintptr(sid), 5 /* WTSUserName */, uintptr(unsafe.Pointer(&buf)), uintptr(unsafe.Pointer(&n)))
	if r == 0 || buf == nil {
		return ""
	}
	defer procWTSFreeMemory.Call(uintptr(unsafe.Pointer(buf)))
	return syscall.UTF16ToString(unsafe.Slice(buf, n/2))
}

func userToken() (syscall.Token, error) {
	sid, ok := activeSession()
	if !ok {
		return 0, fmt.Errorf("không có phiên đăng nhập")
	}
	var tok syscall.Token
	r, _, err := procWTSQueryUserToken.Call(uintptr(sid), uintptr(unsafe.Pointer(&tok)))
	if r == 0 {
		return 0, fmt.Errorf("chưa đăng nhập Windows (%v)", err)
	}
	return tok, nil
}

func userProfileDir() string {
	tok, err := userToken()
	if err != nil {
		return ""
	}
	defer tok.Close()
	buf := make([]uint16, 512)
	n := uint32(len(buf))
	r, _, _ := procGetUserProfileDirectoryW.Call(uintptr(tok), uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&n)))
	if r == 0 {
		return ""
	}
	return syscall.UTF16ToString(buf)
}

// runInUserSession starts a program on the signed-in user's desktop (the agent runs as SYSTEM).
func runInUserSession(exe string, args ...string) error {
	_, err := startInUser(exe, args, launchOpts{})
	return err
}

// runInUserSessionQuiet starts a program minimized and without taking focus (the user is busy on the PC).
func runInUserSessionQuiet(exe string, args ...string) error {
	_, err := startInUser(exe, args, launchOpts{show: 7 /* SW_SHOWMINNOACTIVE */})
	return err
}

type launchOpts struct {
	show     uint16        // ShowWindow value; 0 = program default
	noWindow bool          // console program without a window (probes)
	wait     time.Duration // >0: wait for exit and return its exit code
}

func startInUser(exe string, args []string, o launchOpts) (uint32, error) {
	tok, err := userToken()
	if err != nil {
		return 0, err
	}
	defer tok.Close()
	var env uintptr
	if r, _, e := procCreateEnvironmentBlock.Call(uintptr(unsafe.Pointer(&env)), uintptr(tok), 0); r == 0 {
		return 0, fmt.Errorf("CreateEnvironmentBlock: %v", e)
	}
	defer procDestroyEnvironmentBlock.Call(env)
	cmd := syscall.EscapeArg(exe)
	for _, a := range args {
		cmd += " " + syscall.EscapeArg(a)
	}
	cmdp, _ := syscall.UTF16PtrFromString(cmd)
	desk, _ := syscall.UTF16PtrFromString(`winsta0\default`)
	dir, _ := syscall.UTF16PtrFromString(filepath.Dir(exe))
	si := syscall.StartupInfo{Desktop: desk}
	si.Cb = uint32(unsafe.Sizeof(si))
	if o.show != 0 {
		si.Flags |= 0x1 // STARTF_USESHOWWINDOW
		si.ShowWindow = o.show
	}
	flags := uintptr(0x00000400) // CREATE_UNICODE_ENVIRONMENT
	if o.noWindow {
		flags |= 0x08000000 // CREATE_NO_WINDOW
	} else {
		flags |= 0x00000010 // CREATE_NEW_CONSOLE
	}
	var pi syscall.ProcessInformation
	r, _, e := procCreateProcessAsUserW.Call(
		uintptr(tok), 0, uintptr(unsafe.Pointer(cmdp)), 0, 0, 0,
		flags, env, uintptr(unsafe.Pointer(dir)), uintptr(unsafe.Pointer(&si)), uintptr(unsafe.Pointer(&pi)),
	)
	if r == 0 {
		return 0, fmt.Errorf("CreateProcessAsUser: %v", e)
	}
	syscall.CloseHandle(pi.Thread)
	defer syscall.CloseHandle(pi.Process)
	if o.wait <= 0 {
		return 0, nil
	}
	if ev, _ := syscall.WaitForSingleObject(pi.Process, uint32(o.wait/time.Millisecond)); ev != syscall.WAIT_OBJECT_0 {
		_ = syscall.TerminateProcess(pi.Process, 1)
		return 0, fmt.Errorf("probe timed out")
	}
	var code uint32
	if err := syscall.GetExitCodeProcess(pi.Process, &code); err != nil {
		return 0, err
	}
	return code, nil
}

var procPostMessageW = user32.NewProc("PostMessageW")

// monitorOff runs inside the user's session ("pcagent monitor-off"): ask every window to power the monitor down.
func monitorOff() {
	const hwndBroadcast, wmSyscommand, scMonitorpower = 0xFFFF, 0x0112, 0xF170
	procPostMessageW.Call(hwndBroadcast, wmSyscommand, scMonitorpower, 2)
}

// monitorOffInUser runs "pcagent monitor-off" on the user's desktop.
func monitorOffInUser() {
	if exe, err := os.Executable(); err == nil {
		_, _ = startInUser(exe, []string{"monitor-off"}, launchOpts{noWindow: true, wait: 5 * time.Second})
	}
}

// ---- Is someone using the PC right now?

var (
	user32               = syscall.NewLazyDLL("user32.dll")
	procGetLastInputInfo = user32.NewProc("GetLastInputInfo")
	procGetTickCount     = kernel32.NewProc("GetTickCount")
)

// probeIdle runs inside the user's session ("pcagent probe-idle"): exit code = seconds since last input.
func probeIdle() int {
	var lii struct {
		cbSize uint32
		dwTime uint32
	}
	lii.cbSize = 8
	if r, _, _ := procGetLastInputInfo.Call(uintptr(unsafe.Pointer(&lii))); r == 0 {
		return 99999
	}
	tick, _, _ := procGetTickCount.Call()
	idle := (uint32(tick) - lii.dwTime) / 1000
	if idle > 99999 {
		idle = 99999
	}
	return int(idle)
}

var idleCache struct {
	sync.Mutex
	at  time.Time
	sec int
	ok  bool
}

// userIdleSeconds: GetLastInputInfo only sees the caller's own session, so ask a tiny probe running
// on the user's desktop. ok=false when nobody is signed in.
func userIdleSeconds() (int, bool) {
	idleCache.Lock()
	defer idleCache.Unlock()
	if time.Since(idleCache.at) < 20*time.Second {
		return idleCache.sec, idleCache.ok
	}
	idleCache.at = time.Now()
	idleCache.ok = false
	if consoleUser() == "" {
		return 0, false
	}
	exe, err := os.Executable()
	if err != nil {
		return 0, false
	}
	code, err := startInUser(exe, []string{"probe-idle"}, launchOpts{noWindow: true, wait: 5 * time.Second})
	if err != nil {
		return 0, false
	}
	idleCache.sec, idleCache.ok = int(code), true
	return idleCache.sec, true
}

// userPresent: someone touched the mouse/keyboard in the last 3 minutes.
func userPresent() bool {
	s, ok := userIdleSeconds()
	return ok && s < 180
}

func processRunning(image string) bool {
	snap, err := syscall.CreateToolhelp32Snapshot(syscall.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return false
	}
	defer syscall.CloseHandle(snap)
	var pe syscall.ProcessEntry32
	pe.Size = uint32(unsafe.Sizeof(pe))
	for err = syscall.Process32First(snap, &pe); err == nil; err = syscall.Process32Next(snap, &pe) {
		if strings.EqualFold(syscall.UTF16ToString(pe.ExeFile[:]), image) {
			return true
		}
	}
	return false
}

func firstExisting(paths ...string) string {
	for _, p := range paths {
		if p == "" {
			continue
		}
		if fi, err := os.Stat(p); err == nil && !fi.IsDir() {
			return p
		}
	}
	return ""
}

func chromePath() string {
	prof := userProfileDir()
	return firstExisting(
		filepath.Join(os.Getenv("ProgramFiles"), `Google\Chrome\Application\chrome.exe`),
		filepath.Join(os.Getenv("ProgramFiles(x86)"), `Google\Chrome\Application\chrome.exe`),
		filepath.Join(prof, `AppData\Local\Google\Chrome\Application\chrome.exe`),
	)
}

// claudeLaunch returns how to start the Claude desktop app: a classic install's exe, or (for the
// Microsoft Store / MSIX build) explorer.exe with its shell:AppsFolder app id.
func claudeLaunch() (string, []string) {
	prof := userProfileDir()
	if prof != "" {
		if p := firstExisting(
			filepath.Join(prof, `AppData\Local\AnthropicClaude\claude.exe`),
			filepath.Join(prof, `AppData\Local\Programs\Claude\Claude.exe`),
			filepath.Join(prof, `AppData\Local\Programs\claude\Claude.exe`),
		); p != "" {
			return p, nil
		}
	}
	if aumid := claudeAUMID(prof); aumid != "" {
		win := os.Getenv("SystemRoot")
		if win == "" {
			win = `C:\Windows`
		}
		return filepath.Join(win, "explorer.exe"), []string{`shell:AppsFolder\` + aumid}
	}
	return "", nil
}

var appIDRe = regexp.MustCompile(`<Application\s[^>]*\bId="([^"]+)"`)

// claudeAUMID finds the packaged Claude app's id, e.g. "Claude_pzs8sxrjxfjjc!Claude".
func claudeAUMID(prof string) string {
	pf := os.Getenv("ProgramFiles")
	if pf == "" {
		pf = `C:\Program Files`
	}
	dirs, _ := filepath.Glob(filepath.Join(pf, "WindowsApps", "Claude_*__*"))
	sort.Strings(dirs)
	for i := len(dirs) - 1; i >= 0; i-- {
		base := filepath.Base(dirs[i])
		if strings.Contains(base, "_neutral_") {
			continue // resource packs
		}
		pub := base[strings.LastIndex(base, "__")+2:]
		id := "Claude"
		if b, err := os.ReadFile(filepath.Join(dirs[i], "AppxManifest.xml")); err == nil {
			if m := appIDRe.FindSubmatch(b); m != nil {
				id = string(m[1])
			}
		}
		return "Claude_" + pub + "!" + id
	}
	// No access to WindowsApps: fall back to the per-user package data folder.
	if prof != "" {
		if pk, _ := filepath.Glob(filepath.Join(prof, `AppData\Local\Packages\Claude_*`)); len(pk) > 0 {
			return filepath.Base(pk[0]) + "!Claude"
		}
	}
	return ""
}

// noPasswordOnWake reports whether "Require sign-in on wakeup" (CONSOLELOCK) is off on AC.
// CONSOLELOCK is a hidden setting on many PCs, so plain "powercfg /q" leaves it out: use /qh.
func noPasswordOnWake() bool {
	for _, q := range []string{"/qh", "/q"} {
		out, err := run("powercfg", q, "SCHEME_CURRENT", "SUB_NONE", "CONSOLELOCK")
		if err != nil {
			continue
		}
		if ac, ok := parseACIndex(out); ok {
			return ac == 0
		}
	}
	// Fall back to what we last set ourselves.
	if c, err := loadConfig(); err == nil {
		return c.NoPasswordOnWake
	}
	return false
}

func setNoPasswordOnWake(on bool) error {
	v := "1"
	if on {
		v = "0"
	}
	for _, args := range [][]string{
		{"/setacvalueindex", "SCHEME_CURRENT", "SUB_NONE", "CONSOLELOCK", v},
		{"/setdcvalueindex", "SCHEME_CURRENT", "SUB_NONE", "CONSOLELOCK", v},
		{"/setactive", "SCHEME_CURRENT"},
	} {
		if out, err := run("powercfg", args...); err != nil {
			return fmt.Errorf("powercfg: %v %s", err, out)
		}
	}
	if c, err := loadConfig(); err == nil {
		c.NoPasswordOnWake = on
		_ = saveConfig(c)
	}
	return nil
}

// lastWakeSource returns powercfg's description of what woke the PC last.
func lastWakeSource() string {
	out, _ := run("powercfg", "/lastwake")
	return out
}

// detachedRestart re-launches the agent's scheduled task a few seconds after this process exits.
func detachedRestart() error {
	cmd := exec.Command("cmd.exe", "/c", "ping -n 4 127.0.0.1 >nul & schtasks /run /tn "+taskName)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x00000008 | 0x00000200 | 0x08000000}
	return cmd.Start()
}
