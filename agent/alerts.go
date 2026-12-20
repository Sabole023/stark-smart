package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"time"
)

// Alerts and reports reach the phone through a secret ntfy.sh topic (no account, no server of our own):
//   <topic>-out : PC → phone (manual power-on alerts, AutoBro reports)
//   <topic>-in  : phone → PC ("I'm about to wake you" intents)
// Message text is kept short and contains nothing secret.

const ntfyBase = "https://ntfy.sh"

var httpc = &http.Client{Timeout: 15 * time.Second}

func ntfyPublish(title, msg string, priority int, tags ...string) {
	ntfyPublishActions(title, msg, priority, nil, tags...)
}

// ntfyAction builds a notification button that posts `body` to the phone → PC topic.
// (Buttons work when the free ntfy app is subscribed; the PC polls the topic while waiting.)
func ntfyAction(label, body string) map[string]any {
	c, err := loadConfig()
	if err != nil || c.NtfyTopic == "" {
		return nil
	}
	return map[string]any{"action": "http", "label": label, "url": ntfyBase + "/" + c.NtfyTopic + "-in", "method": "POST", "body": body, "clear": true}
}

func ntfyPublishActions(title, msg string, priority int, actions []map[string]any, tags ...string) {
	c, err := loadConfig()
	if err != nil || c.NtfyTopic == "" {
		return
	}
	m := map[string]any{"topic": c.NtfyTopic + "-out", "title": title, "message": msg, "priority": priority, "tags": tags}
	var acts []map[string]any
	for _, a := range actions {
		if a != nil {
			acts = append(acts, a)
		}
	}
	if len(acts) > 0 {
		m["actions"] = acts
	}
	body, _ := json.Marshal(m)
	for attempt := 0; attempt < 5; attempt++ {
		resp, err := httpc.Post(ntfyBase, "application/json", bytes.NewReader(body))
		if err == nil {
			resp.Body.Close()
			if resp.StatusCode < 300 {
				return
			}
		}
		time.Sleep(time.Duration(10*(attempt+1)) * time.Second) // network may still be coming up
	}
	logf("Không gửi được thông báo tới điện thoại: %s", title)
}

// phoneMessagesSince returns the phone → PC messages posted after `since`.
func phoneMessagesSince(since time.Time) []string {
	c, err := loadConfig()
	if err != nil || c.NtfyTopic == "" {
		return nil
	}
	url := fmt.Sprintf("%s/%s-in/json?poll=1&since=%d", ntfyBase, c.NtfyTopic, since.Unix())
	resp, err := httpc.Get(url)
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	var out []string
	sc := bufio.NewScanner(resp.Body)
	for sc.Scan() {
		var m struct {
			Event   string `json:"event"`
			Message string `json:"message"`
		}
		if json.Unmarshal(sc.Bytes(), &m) == nil && m.Event == "message" {
			out = append(out, strings.TrimSpace(m.Message))
		}
	}
	return out
}

// phoneIntentSince reports whether the phone announced a wake-up after `since`.
func phoneIntentSince(since time.Time) bool {
	for _, m := range phoneMessagesSince(since) {
		if strings.HasPrefix(m, "wake") {
			return true
		}
	}
	return false
}

func classifyWake(src string) string {
	s := strings.ToLower(src)
	switch {
	case strings.Contains(s, "wake timer") || strings.Contains(s, "timer"):
		return "timer"
	case strings.Contains(s, "ethernet") || strings.Contains(s, "network") || strings.Contains(s, "i225") || strings.Contains(s, "lan"):
		return "wol"
	case strings.Contains(s, "power button"):
		return "button"
	case strings.Contains(s, "hid") || strings.Contains(s, "keyboard") || strings.Contains(s, "mouse") || strings.Contains(s, "usb"):
		return "input"
	}
	return "unknown"
}

// previousEndedWithRestart: a boot right after a restart (Windows Update, the app's restart button) is expected.
func previousEndedWithRestart() bool {
	evs, err := queryEvents(2)
	if err != nil {
		return false
	}
	ss := buildSessions(evs, stats.segments(), time.Now())
	if len(ss) < 2 {
		return false
	}
	return ss[len(ss)-2].EndKind == "restart"
}

// watchPowerOn decides whether a boot/wake came from the phone or the schedule; if not, it alerts the phone.
func watchPowerOn(kind string) {
	at := time.Now()
	verb := "khởi động"
	if kind == "resume" {
		verb = "thức dậy"
	}
	time.Sleep(20 * time.Second) // let the network come up
	cause := "boot"
	if kind == "resume" {
		cause = classifyWake(lastWakeSource())
	}
	if cause == "timer" {
		act("power", "PC tự %s theo hẹn giờ (lịch trình / AutoBro)", verb)
		return
	}
	if kind == "boot" && previousEndedWithRestart() {
		act("power", "PC khởi động lại xong")
		return
	}
	if auto.plannedNear(at) || sched.startNear(at) {
		// the phone's backup Wake-on-LAN for a planned start – still require its intent for a cold boot
		if cause == "wol" {
			act("power", "PC %s theo lịch (điện thoại gửi lệnh bật)", verb)
			return
		}
	}
	// The phone posts its "wake" intent *before* sending Wake-on-LAN, so it is normally there already;
	// keep checking for a short while only in case the network is still coming up.
	deadline := at.Add(100 * time.Second)
	for {
		if phoneIntentSince(at.Add(-12 * time.Minute)) {
			act("power", "PC %s từ điện thoại", verb)
			return
		}
		if time.Now().After(deadline) {
			break
		}
		time.Sleep(15 * time.Second)
	}
	how := map[string]string{
		"boot":    "khởi động (có thể bằng nút nguồn)",
		"button":  "bật bằng nút nguồn",
		"input":   "đánh thức bằng chuột/bàn phím",
		"wol":     "đánh thức qua mạng nhưng không phải từ Stark Link",
		"unknown": "bật lên",
	}[cause]
	user := consoleUser()
	extra := ""
	if user != "" {
		extra = " · đang đăng nhập: " + user
	}
	act("alert", "⚠️ PC được %s lúc %s", how, at.Format("15:04"))
	ntfyPublish("⚠️ PC vừa được bật thủ công", fmt.Sprintf("PC được %s lúc %s%s.", how, at.Format("15:04 02/01"), extra), 5, "warning")
}

func (sc *scheduler) startNear(t time.Time) bool {
	sc.mu.Lock()
	s := sc.s
	sc.mu.Unlock()
	if !s.Enabled || !s.AutoOn {
		return false
	}
	for _, back := range []int{0, -1} {
		if st, _, ok := s.window(midnight(t).AddDate(0, 0, back)); ok {
			if d := t.Sub(st); d > -5*time.Minute && d < 10*time.Minute {
				return true
			}
		}
	}
	return false
}
