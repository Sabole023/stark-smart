package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// Activity is one line of the "what happened on the PC" feed shown on the phone's main screen.
type Activity struct {
	T    int64  `json:"t"`
	Kind string `json:"kind"` // power | auto | report | alert | schedule | user | system
	Text string `json:"text"`
}

const keepActivities = 200

var activityLog = struct {
	mu     sync.Mutex
	items  []Activity
	loaded bool
}{}

func activityPath() string { return filepath.Join(dataDir(), "activity.json") }

// act records an activity (and writes it to the log file too).
func act(kind, format string, a ...any) {
	text := fmt.Sprintf(format, a...)
	logf("[%s] %s", kind, text)
	activityLog.mu.Lock()
	defer activityLog.mu.Unlock()
	loadActivitiesLocked()
	activityLog.items = append(activityLog.items, Activity{T: time.Now().Unix(), Kind: kind, Text: text})
	if n := len(activityLog.items); n > keepActivities {
		activityLog.items = activityLog.items[n-keepActivities:]
	}
	b, _ := json.Marshal(activityLog.items)
	tmp := activityPath() + ".tmp"
	if os.WriteFile(tmp, b, 0o644) == nil {
		_ = os.Rename(tmp, activityPath())
	}
}

func loadActivitiesLocked() {
	if activityLog.loaded {
		return
	}
	activityLog.loaded = true
	if b, err := os.ReadFile(activityPath()); err == nil {
		_ = json.Unmarshal(b, &activityLog.items)
	}
}

// recentActivities returns the newest n entries, newest first.
func recentActivities(n int) []Activity {
	activityLog.mu.Lock()
	defer activityLog.mu.Unlock()
	loadActivitiesLocked()
	out := make([]Activity, 0, n)
	for i := len(activityLog.items) - 1; i >= 0 && len(out) < n; i-- {
		out = append(out, activityLog.items[i])
	}
	return out
}

// watchSignIn notes when someone signs in to / out of Windows on the console.
func watchSignIn() {
	last := consoleUser()
	for range time.Tick(20 * time.Second) {
		u := consoleUser()
		if u == last {
			continue
		}
		switch {
		case u != "" && last == "":
			act("user", "%s đã vào Windows", u)
		case u == "" && last != "":
			act("user", "%s đã đăng xuất Windows", last)
		default:
			act("user", "Đổi người dùng: %s → %s", last, u)
		}
		last = u
	}
}
