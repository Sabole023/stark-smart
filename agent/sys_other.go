//go:build !windows

package main

import (
	"errors"
	"os/exec"
	"time"
)

// Stubs so the platform-independent logic can be unit-tested on Linux.
func setConsoleUTF8()                      {}
func hideWindow(c *exec.Cmd) *exec.Cmd     { return c }
func uptime() time.Duration                { return time.Hour }
func readCPU() (cpuTimes, error)           { return cpuTimes{}, errors.New("n/a") }
func readMemory() (uint64, uint64, error)  { return 0, 0, errors.New("n/a") }
func findLANInterface() (*netIface, error) { return nil, errors.New("n/a") }
func readCounters(*netIface) (ifCounters, error) {
	return ifCounters{}, errors.New("n/a")
}
func doPower(string) error { return errors.New("n/a") }

func showUserMessage(title, msg string, timeoutSec int) int { return msgTimeout }
func holdAwake(on bool)                                     {}
func wakeDisplay()                                          {}
func applyWakeTask(s Schedule) error                        { return nil }

const wakeTaskName = "PCRemoteWake"

func consoleUser() string                                    { return "" }
func runInUserSession(exe string, args ...string) error      { return errors.New("n/a") }
func runInUserSessionQuiet(exe string, args ...string) error { return errors.New("n/a") }
func probeIdle() int                                         { return 99999 }
func monitorOff()                                            {}
func monitorOffInUser()                                      {}
func userIdleSeconds() (int, bool)                           { return 0, false }
func userPresent() bool                                      { return false }
func processRunning(image string) bool                       { return false }
func chromePath() string                                     { return "" }
func claudeLaunch() (string, []string)                       { return "", nil }
func noPasswordOnWake() bool                                 { return false }
func setNoPasswordOnWake(on bool) error                      { return nil }
func lastWakeSource() string                                 { return "" }
func detachedRestart() error                                 { return nil }
func applyAutoWakeTask(evs []AutoEvent) error                { return nil }

const autoWakeTaskName = "StarkLinkAutoWake"
