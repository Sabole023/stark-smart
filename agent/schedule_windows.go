//go:build windows

package main

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	wtsapi32                         = syscall.NewLazyDLL("wtsapi32.dll")
	procWTSSendMessageW              = wtsapi32.NewProc("WTSSendMessageW")
	procWTSGetActiveConsoleSessionId = kernel32.NewProc("WTSGetActiveConsoleSessionId")
	procSetThreadExecutionState      = kernel32.NewProc("SetThreadExecutionState")
)

const (
	esContinuous      = 0x80000000
	esSystemRequired  = 0x00000001
	esDisplayRequired = 0x00000002

	mbOKCancel      = 0x00000001
	mbIconWarning   = 0x00000030
	mbSetForeground = 0x00010000
	mbTopMost       = 0x00040000
)

// showUserMessage pops a message box on the signed-in user's desktop (the agent itself runs
// as SYSTEM in session 0) and waits for a click or the timeout. Returns msgOK/msgCancel/msgTimeout.
func showUserMessage(title, msg string, timeoutSec int) int {
	sid, _, _ := procWTSGetActiveConsoleSessionId.Call()
	if uint32(sid) == 0xFFFFFFFF {
		time.Sleep(time.Duration(timeoutSec) * time.Second)
		return msgTimeout
	}
	t, _ := syscall.UTF16FromString(title)
	m, _ := syscall.UTF16FromString(msg)
	var resp uint32
	r, _, err := procWTSSendMessageW.Call(
		0, // WTS_CURRENT_SERVER_HANDLE
		sid,
		uintptr(unsafe.Pointer(&t[0])), uintptr((len(t)-1)*2),
		uintptr(unsafe.Pointer(&m[0])), uintptr((len(m)-1)*2),
		mbOKCancel|mbIconWarning|mbSetForeground|mbTopMost,
		uintptr(timeoutSec),
		uintptr(unsafe.Pointer(&resp)),
		1, // wait
	)
	if r == 0 {
		logf("Không hiện được cảnh báo: %v", err)
		time.Sleep(time.Duration(timeoutSec) * time.Second)
		return msgTimeout
	}
	return int(resp)
}

var awakeCh = make(chan bool, 4)

func init() {
	// SetThreadExecutionState(ES_CONTINUOUS…) belongs to the calling thread, so one locked thread owns it.
	go func() {
		runtime.LockOSThread()
		for on := range awakeCh {
			if on {
				procSetThreadExecutionState.Call(esContinuous | esSystemRequired)
			} else {
				procSetThreadExecutionState.Call(esContinuous)
			}
		}
	}()
}

func holdAwake(on bool) { awakeCh <- on }

func wakeDisplay() { procSetThreadExecutionState.Call(esSystemRequired | esDisplayRequired) }

const wakeTaskName = "PCRemoteWake"

var dayNames = []string{"Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"}

// applyWakeTask keeps a Task Scheduler task whose only job is to wake the PC (from Sleep or
// Hibernate) at each window start. A fully shut-down PC can't be woken this way – that's what
// the phone's scheduled Wake-on-LAN is for.
func applyWakeTask(s Schedule) error {
	var triggers strings.Builder
	if s.Enabled && s.AutoOn {
		// 2026-01-05 is a Monday; StartBoundary only anchors the weekly trigger.
		for i, d := range s.Days {
			if !d.On {
				continue
			}
			fmt.Fprintf(&triggers, `<CalendarTrigger><StartBoundary>2026-01-%02dT%s:00</StartBoundary><Enabled>true</Enabled>`+
				`<ScheduleByWeek><DaysOfWeek><%s /></DaysOfWeek><WeeksInterval>1</WeeksInterval></ScheduleByWeek></CalendarTrigger>`,
				5+i, d.Start, dayNames[i])
		}
	}
	if triggers.Len() == 0 {
		_, _ = run("schtasks", "/delete", "/tn", wakeTaskName, "/f")
		return nil
	}
	// Make sure the power plan honours wake timers.
	_, _ = run("powercfg", "/setacvalueindex", "SCHEME_CURRENT", "SUB_SLEEP", "RTCWAKE", "1")
	_, _ = run("powercfg", "/setdcvalueindex", "SCHEME_CURRENT", "SUB_SLEEP", "RTCWAKE", "1")
	_, _ = run("powercfg", "/setactive", "SCHEME_CURRENT")

	xml := `<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Stark Link: đánh thức PC theo lịch.</Description></RegistrationInfo>
  <Triggers>` + triggers.String() + `</Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>false</StartWhenAvailable>
    <WakeToRun>true</WakeToRun>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author"><Exec><Command>C:\Windows\System32\cmd.exe</Command><Arguments>/c exit 0</Arguments></Exec></Actions>
</Task>`
	path := filepath.Join(os.TempDir(), "pcremote-wake.xml")
	if err := utf16File(path, xml); err != nil {
		return err
	}
	defer os.Remove(path)
	if out, err := run("schtasks", "/create", "/tn", wakeTaskName, "/xml", path, "/f"); err != nil {
		return fmt.Errorf("%v %s", err, out)
	}
	return nil
}

const autoWakeTaskName = "StarkLinkAutoWake"

// applyAutoWakeTask registers one-time wake triggers (15 min before each AutoBro slot).
func applyAutoWakeTask(evs []AutoEvent) error {
	var triggers strings.Builder
	now := time.Now()
	for _, e := range evs {
		w := time.Unix(e.At-e.wakeLead(), 0)
		if w.Before(now) {
			continue
		}
		fmt.Fprintf(&triggers, `<TimeTrigger><StartBoundary>%s</StartBoundary><Enabled>true</Enabled></TimeTrigger>`, w.Format("2006-01-02T15:04:05"))
	}
	if triggers.Len() == 0 {
		_, _ = run("schtasks", "/delete", "/tn", autoWakeTaskName, "/f")
		return nil
	}
	_, _ = run("powercfg", "/setacvalueindex", "SCHEME_CURRENT", "SUB_SLEEP", "RTCWAKE", "1")
	_, _ = run("powercfg", "/setactive", "SCHEME_CURRENT")
	xml := `<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo><Description>Stark Link AutoBro: đánh thức PC trước các khung tự động.</Description></RegistrationInfo>
  <Triggers>` + triggers.String() + `</Triggers>
  <Principals><Principal id="Author"><UserId>S-1-5-18</UserId><RunLevel>HighestAvailable</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>false</StartWhenAvailable>
    <WakeToRun>true</WakeToRun>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Enabled>true</Enabled>
  </Settings>
  <Actions Context="Author"><Exec><Command>C:\Windows\System32\cmd.exe</Command><Arguments>/c exit 0</Arguments></Exec></Actions>
</Task>`
	path := filepath.Join(os.TempDir(), "starklink-autowake.xml")
	if err := utf16File(path, xml); err != nil {
		return err
	}
	defer os.Remove(path)
	if out, err := run("schtasks", "/create", "/tn", autoWakeTaskName, "/xml", path, "/f"); err != nil {
		return fmt.Errorf("%v %s", err, out)
	}
	return nil
}
