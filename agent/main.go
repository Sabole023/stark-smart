package main

import (
	"encoding/base64"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
	"unicode/utf16"
)

const taskName = "PCRemoteAgent"
const fwRuleName = "PC Remote Agent"

var (
	logMu  sync.Mutex
	logger *log.Logger
)

func initLog(alsoStdout bool) {
	_ = os.MkdirAll(dataDir(), 0o755)
	if fi, err := os.Stat(logPath()); err == nil && fi.Size() > 2<<20 {
		_ = os.Rename(logPath(), logPath()+".old")
	}
	f, err := os.OpenFile(logPath(), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	var w io.Writer = io.Discard
	if err == nil {
		w = f
	}
	if alsoStdout {
		w = io.MultiWriter(w, os.Stdout)
	}
	logger = log.New(w, "", log.LstdFlags)
}

func logf(format string, a ...any) {
	logMu.Lock()
	defer logMu.Unlock()
	if logger == nil {
		initLog(false)
	}
	logger.Printf(format, a...)
}

func main() {
	setConsoleUTF8()
	cmd := "help"
	if len(os.Args) > 1 {
		cmd = strings.ToLower(os.Args[1])
	}
	var err error
	switch cmd {
	case "run":
		initLog(false)
		err = cmdRun()
	case "install":
		initLog(true)
		err = cmdInstall()
	case "uninstall":
		initLog(true)
		err = cmdUninstall()
	case "pair":
		initLog(true)
		err = cmdPair()
	case "status":
		err = cmdStatus()
	case "internet": // internet on|off – allow control from outside the home network
		initLog(true)
		err = cmdInternet(len(os.Args) > 2 && strings.EqualFold(os.Args[2], "on"))
	case "probe-idle": // started by the agent on the user's desktop
		os.Exit(probeIdle())
	case "monitor-off": // started by the agent on the user's desktop
		monitorOff()
		return
	default:
		fmt.Println("Stark Smart (chương trình PC) " + appVersion)
		fmt.Println("  pcagent install    Cài đặt (cần quyền Administrator)")
		fmt.Println("  pcagent pair       Tạo mã ghép nối mới cho điện thoại")
		fmt.Println("  pcagent status     Kiểm tra agent có đang chạy không")
		fmt.Println("  pcagent internet on|off  Cho phép / chặn điều khiển từ ngoài mạng nhà")
		fmt.Println("  pcagent uninstall  Gỡ cài đặt")
		fmt.Println("  pcagent run        Chạy agent (Task Scheduler gọi lệnh này)")
	}
	if err != nil {
		fmt.Println()
		fmt.Println("LỖI:", err)
		logf("LỖI: %v", err)
		os.Exit(1)
	}
}

func cmdRun() error {
	c, err := ensureConfig()
	if err != nil {
		return err
	}
	logf("Stark Smart (chương trình PC) %s khởi động", appVersion)
	cleanupOldExe()
	go osName() // read the Windows version once, off the request path
	stats.start()
	sched.start()
	auto.start()
	homeAddr.start()
	go watchSignIn()
	if uptime() < 10*time.Minute {
		auto.noteWake(time.Now())
		go watchPowerOn("boot")
		go auto.maybeNap(time.Now())
		if auto.plannedNear(time.Now()) {
			go func() {
				time.Sleep(60 * time.Second)
				ensureApps()
				if quietHours(time.Now()) {
					keepScreenDark()
				}
			}()
		}
	}
	for {
		err := runServer(c)
		logf("Server dừng: %v, thử lại sau 5 giây", err)
		time.Sleep(5 * time.Second)
	}
}

func isAdmin() bool {
	return hideWindow(exec.Command("net", "session")).Run() == nil
}

func run(name string, args ...string) (string, error) {
	out, err := hideWindow(exec.Command(name, args...)).CombinedOutput()
	return strings.TrimSpace(string(out)), err
}

func installDir() string {
	pf := os.Getenv("ProgramFiles")
	if pf == "" {
		pf = `C:\Program Files`
	}
	return filepath.Join(pf, "PCRemote")
}

func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := dst + ".new"
	out, err := os.Create(tmp)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	if err := out.Close(); err != nil {
		return err
	}
	_ = os.Remove(dst)
	return os.Rename(tmp, dst)
}

func stopAgent() {
	_, _ = run("schtasks", "/end", "/tn", taskName)
	_, _ = run("taskkill", "/f", "/im", "pcagent.exe", "/fi", fmt.Sprintf("PID ne %d", os.Getpid()))
	time.Sleep(1500 * time.Millisecond)
}

func utf16File(path, s string) error {
	u := utf16.Encode([]rune(s))
	b := make([]byte, 2+len(u)*2)
	b[0], b[1] = 0xFF, 0xFE
	for i, v := range u {
		binary.LittleEndian.PutUint16(b[2+i*2:], v)
	}
	return os.WriteFile(path, b, 0o644)
}

func taskXML(exe string) string {
	return `<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Stark Link: cho phép điện thoại xem trạng thái và tắt/sleep PC.</Description></RegistrationInfo>
  <Triggers><BootTrigger><Enabled>true</Enabled></BootTrigger></Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RestartOnFailure><Interval>PT1M</Interval><Count>999</Count></RestartOnFailure>
  </Settings>
  <Actions Context="Author"><Exec><Command>"` + exe + `"</Command><Arguments>run</Arguments></Exec></Actions>
</Task>`
}

// powershell -EncodedCommand takes base64 of UTF-16LE.
func runPowerShell(script string) (string, error) {
	u := utf16.Encode([]rune(script))
	b := make([]byte, len(u)*2)
	for i, v := range u {
		binary.LittleEndian.PutUint16(b[i*2:], v)
	}
	return run("powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", base64.StdEncoding.EncodeToString(b))
}

func nicScript(mac string) string {
	dash := strings.ToUpper(strings.ReplaceAll(mac, ":", "-"))
	return `$ErrorActionPreference = 'SilentlyContinue'
$a = Get-NetAdapter -Physical | Where-Object { $_.MacAddress -eq '` + dash + `' } | Select-Object -First 1
if (-not $a) { Write-Output 'Không tìm thấy card mạng'; exit }
Write-Output ('Card mạng: ' + $a.InterfaceDescription)
Set-NetAdapterPowerManagement -Name $a.Name -WakeOnMagicPacket Enabled -WakeOnPattern Disabled -NoRestart
foreach ($kv in @(@('*WakeOnMagicPacket','1'), @('EnablePME','1'), @('S5WakeOnLan','1'), @('*WakeOnPattern','0'), @('WakeOnLink','0'), @('*EEE','0'), @('EEELinkAdvertisement','0'))) {
  $p = Get-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword $kv[0]
  if ($p) {
    Set-NetAdapterAdvancedProperty -Name $a.Name -RegistryKeyword $kv[0] -RegistryValue $kv[1] -NoRestart
    Write-Output ('  ' + $p.DisplayName + ' -> ' + $kv[1])
  }
}
powercfg /deviceenablewake "$($a.InterfaceDescription)" | Out-Null
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f | Out-Null
Write-Output '  Fast Startup -> tắt'
Restart-NetAdapter -Name $a.Name
Start-Sleep -Seconds 6
Write-Output 'Đã khởi động lại card mạng'
`
}

func step(msg string) { fmt.Println("\n▶ " + msg) }

func cmdInstall() error {
	if !isAdmin() {
		return fmt.Errorf("cần chạy bằng quyền Administrator (chuột phải → Run as administrator)")
	}
	fmt.Println("==============================================")
	fmt.Println("   STARK LINK AGENT " + appVersion + " — CÀI ĐẶT")
	fmt.Println("==============================================")

	step("Dừng bản cũ (nếu có)")
	stopAgent()

	step("Chép chương trình vào " + installDir())
	self, err := os.Executable()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(installDir(), 0o755); err != nil {
		return err
	}
	exe := filepath.Join(installDir(), "pcagent.exe")
	if !strings.EqualFold(filepath.Clean(self), filepath.Clean(exe)) {
		if err := copyFile(self, exe); err != nil {
			return fmt.Errorf("chép file: %w", err)
		}
	}

	step("Tạo cấu hình và mã truy cập")
	c, err := ensureConfig()
	if err != nil {
		return err
	}

	it, err := findLANInterface()
	if err != nil {
		return err
	}
	fmt.Printf("  Card mạng: %s  IP: %s  MAC: %s\n", it.Name, it.IPv4, strings.ToUpper(it.MAC.String()))

	step("Mở tường lửa cổng " + fmt.Sprint(c.Port) + " (chỉ cho mạng nhà + VPN)")
	_, _ = run("netsh", "advfirewall", "firewall", "delete", "rule", "name="+fwRuleName)
	if out, err := run("netsh", "advfirewall", "firewall", "add", "rule", "name="+fwRuleName, "dir=in", "action=allow",
		"protocol=TCP", fmt.Sprintf("localport=%d", c.Port), "remoteip="+firewallRemote(c), "profile=any",
		"program="+exe, "enable=yes"); err != nil {
		return fmt.Errorf("tường lửa: %v %s", err, out)
	}

	step("Bật Wake-on-LAN cho card mạng và tắt Fast Startup")
	if out, err := runPowerShell(nicScript(it.MAC.String())); err != nil {
		fmt.Println("  (cảnh báo) ", err, out)
	} else {
		fmt.Println(out)
	}

	step("Đăng ký tự chạy khi bật máy (Task Scheduler)")
	xmlPath := filepath.Join(os.TempDir(), "pcremote-task.xml")
	if err := utf16File(xmlPath, taskXML(exe)); err != nil {
		return err
	}
	if out, err := run("schtasks", "/create", "/tn", taskName, "/xml", xmlPath, "/f"); err != nil {
		return fmt.Errorf("schtasks: %v %s", err, out)
	}
	_ = os.Remove(xmlPath)
	if out, err := run("schtasks", "/run", "/tn", taskName); err != nil {
		return fmt.Errorf("chạy task: %v %s", err, out)
	}

	step("Kiểm tra agent")
	ok := false
	for i := 0; i < 15; i++ {
		time.Sleep(time.Second)
		if pingLocal(c.Port) {
			ok = true
			break
		}
	}
	if !ok {
		return fmt.Errorf("agent không phản hồi; xem log tại %s", logPath())
	}
	fmt.Println("  Agent đang chạy ✓")

	return printPIN(c, it)
}

func pingLocal(port int) bool {
	cl := &http.Client{Timeout: 2 * time.Second}
	r, err := cl.Get(fmt.Sprintf("http://127.0.0.1:%d/api/ping", port))
	if err != nil {
		return false
	}
	r.Body.Close()
	return r.StatusCode == 200
}

func printPIN(c *Config, it *netIface) error {
	pin, err := newPairPIN(c, 15*time.Minute)
	if err != nil {
		return err
	}
	fmt.Println()
	fmt.Println("╔════════════════════════════════════════════╗")
	fmt.Printf("║   MÃ GHÉP NỐI:   %s %s                   ║\n", pin[:3], pin[3:])
	fmt.Println("╠════════════════════════════════════════════╣")
	fmt.Printf("║   IP PC:  %-33s║\n", it.IPv4.String())
	fmt.Printf("║   MAC:    %-33s║\n", strings.ToUpper(it.MAC.String()))
	fmt.Println("║   Mã có hiệu lực 15 phút.                  ║")
	fmt.Println("╚════════════════════════════════════════════╝")
	fmt.Println("Mở app Stark Smart trên iPhone/Mac (đang dùng mạng nhà) → nhập IP PC và mã ghép nối ở trên.")
	return nil
}

func cmdPair() error {
	if !isAdmin() {
		return fmt.Errorf("cần chạy bằng quyền Administrator")
	}
	c, err := ensureConfig()
	if err != nil {
		return err
	}
	it, err := findLANInterface()
	if err != nil {
		return err
	}
	return printPIN(c, it)
}

func cmdStatus() error {
	c, err := loadConfig()
	if err != nil {
		return fmt.Errorf("chưa cài đặt")
	}
	if pingLocal(c.Port) {
		fmt.Println("Agent đang chạy ✓ (cổng", c.Port, ")")
	} else {
		fmt.Println("Agent KHÔNG chạy. Thử chạy lại CAI DAT.bat")
	}
	return nil
}

func cmdUninstall() error {
	if !isAdmin() {
		return fmt.Errorf("cần chạy bằng quyền Administrator")
	}
	step("Gỡ Stark Smart (chương trình PC)")
	stopAgent()
	_, _ = run("schtasks", "/delete", "/tn", taskName, "/f")
	_, _ = run("schtasks", "/delete", "/tn", wakeTaskName, "/f")
	_, _ = run("schtasks", "/delete", "/tn", autoWakeTaskName, "/f")
	_, _ = run("netsh", "advfirewall", "firewall", "delete", "rule", "name="+fwRuleName)
	_ = os.RemoveAll(installDir())
	_ = os.RemoveAll(dataDir())
	fmt.Println("Đã gỡ Stark Smart (chương trình PC). (Cài đặt Wake-on-LAN của card mạng được giữ nguyên.)")
	return nil
}

// cmdInternet turns remote (internet) access on or off: config + Windows firewall rule.
func cmdInternet(on bool) error {
	if !isAdmin() {
		return fmt.Errorf("cần chạy bằng quyền Administrator")
	}
	c, err := ensureConfig()
	if err != nil {
		return err
	}
	c.AllowInternet = on
	if err := saveConfig(c); err != nil {
		return err
	}
	exe, _ := os.Executable()
	_, _ = run("netsh", "advfirewall", "firewall", "delete", "rule", "name="+fwRuleName)
	if out, err := run("netsh", "advfirewall", "firewall", "add", "rule", "name="+fwRuleName, "dir=in", "action=allow",
		"protocol=TCP", fmt.Sprintf("localport=%d", c.Port), "remoteip="+firewallRemote(c), "profile=any",
		"program="+exe, "enable=yes"); err != nil {
		return fmt.Errorf("tường lửa: %v %s", err, out)
	}
	if on {
		fmt.Println("ĐÃ BẬT điều khiển từ xa qua internet.")
		fmt.Printf("Trên router, mở (chuyển tiếp) cổng TCP %d về IP của máy này.\n", c.Port)
		fmt.Println("Ghép nối vẫn chỉ làm được trong mạng nhà; mọi lệnh từ ngoài đều cần mã truy cập.")
	} else {
		fmt.Println("ĐÃ TẮT: chỉ điều khiển được trong mạng nhà.")
	}
	logf("Điều khiển qua internet: %v", on)
	return nil
}
