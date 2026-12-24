package main

import (
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// AutoBro: wake the PC for planned automation slots (e.g. Shopee voucher hours), make sure Windows,
// Chrome and the Claude app are ready, collect reports, and put the PC back to sleep afterwards.

type AutoEvent struct {
	At            int64  `json:"at"` // when the PC must be ready (unix)
	Label         string `json:"label"`
	SleepAfterMin int    `json:"sleepAfterMin"`         // 0 = stay on
	EndAction     string `json:"endAction,omitempty"`   // "sleep" (default) or "shutdown" when the job is done
	WakeLeadMin   int    `json:"wakeLeadMin,omitempty"` // Windows wake timer this many minutes before At (default 15)
	Nap           bool   `json:"nap,omitempty"`         // after a cold boot long before At: open apps, then sleep until the wake timer
}

// wakeLead is how long before the slot the PC's own wake timer fires.
func (e AutoEvent) wakeLead() int64 {
	if e.WakeLeadMin > 0 {
		return int64(e.WakeLeadMin) * 60
	}
	return autoLeadSec
}

type AutoReport struct {
	Time    int64         `json:"time"`
	Task    string        `json:"task"`
	Status  string        `json:"status"` // ok | fail | info
	Message string        `json:"message"`
	Slot    int64         `json:"slot,omitempty"`  // the AutoBro slot (unix) this report belongs to
	Items   []VoucherItem `json:"items,omitempty"` // one line per voucher the task tried
}

// VoucherItem is one voucher from a Shopee run, as reported by the Claude task.
type VoucherItem struct {
	Name   string `json:"name"`             // e.g. "Mã Freeship Xtra"
	Value  string `json:"value,omitempty"`  // e.g. "Giảm 50k" / "Giảm 15% tối đa 100k"
	Min    string `json:"min,omitempty"`    // minimum order, e.g. "Đơn từ 300k"
	Expiry string `json:"expiry,omitempty"` // e.g. "31/12"
	Status string `json:"status"`           // ok (saved) | fail (sold out / error)
	Link   string `json:"link,omitempty"`   // the voucher's own page on shopee.vn ("Điều Kiện"), if it has one
	Start  string `json:"start,omitempty"`  // usable from, "2026-12-25T00:00" (Vietnam time)
	End    string `json:"end,omitempty"`    // usable until, same form
	Used   int    `json:"used,omitempty"`   // "Đã dùng 98%" when the task looked
	Type   string `json:"type,omitempty"`   // vip | xtra | live | brand | other
}

// clean drops fields the phone could not use.
func (v *VoucherItem) clean() {
	v.Link = shopeeLink(v.Link)
	for _, p := range []*string{&v.Start, &v.End} {
		if _, err := time.Parse("2006-01-02T15:04", *p); err != nil {
			*p = ""
		}
	}
	if v.Used < 0 || v.Used > 100 {
		v.Used = 0
	}
	switch v.Type {
	case "vip", "xtra", "live", "brand", "other":
	default:
		v.Type = ""
	}
}

// shopeeLink keeps only plain https links to shopee.vn: the phone opens them.
func shopeeLink(s string) string {
	s = strings.TrimSpace(s)
	if strings.HasPrefix(s, "/") && !strings.HasPrefix(s, "//") {
		s = "https://shopee.vn" + s
	}
	u, err := url.Parse(s)
	if err != nil || len(s) > 700 || u.Scheme != "https" || u.Host != "shopee.vn" || u.User != nil {
		return ""
	}
	return u.String()
}

type autoFile struct {
	Events  []AutoEvent  `json:"events"`
	Reports []AutoReport `json:"reports"`
}

type autoState struct {
	mu      sync.Mutex
	f       autoFile
	hmu     sync.Mutex
	handled map[int64]bool
}

// once returns true the first time it is called with key.
func (a *autoState) once(key int64) bool {
	a.hmu.Lock()
	defer a.hmu.Unlock()
	if a.handled[key] {
		return false
	}
	a.handled[key] = true
	return true
}

var auto = &autoState{handled: map[int64]bool{}}

func autoPath() string { return filepath.Join(dataDir(), "autobro.json") }

func (a *autoState) load() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if b, err := os.ReadFile(autoPath()); err == nil {
		_ = json.Unmarshal(b, &a.f)
	}
}

func (a *autoState) saveLocked() {
	b, _ := json.MarshalIndent(a.f, "", " ")
	_ = os.WriteFile(autoPath(), b, 0o644)
}

func (a *autoState) setPlan(evs []AutoEvent) error {
	now := time.Now().Unix()
	var keep []AutoEvent
	for _, e := range evs {
		if e.At > now && e.At < now+30*86400 && e.SleepAfterMin >= 0 && e.SleepAfterMin <= 240 {
			if len(e.Label) > 60 {
				e.Label = e.Label[:60]
			}
			keep = append(keep, e)
		}
	}
	a.mu.Lock()
	for _, old := range a.f.Events {
		if old.At <= now && old.At > now-2*3600 {
			dup := false
			for _, e := range keep {
				dup = dup || e.At == old.At
			}
			if !dup {
				keep = append(keep, old)
			}
		}
	}
	a.mu.Unlock()
	sort.Slice(keep, func(i, j int) bool { return keep[i].At < keep[j].At })
	if len(keep) > 60 {
		keep = keep[:60]
	}
	a.mu.Lock()
	a.f.Events = keep
	a.saveLocked()
	a.mu.Unlock()
	logf("AutoBro: đã nhận %d khung tự động", len(keep))
	return applyAutoWakeTask(keep)
}

func (a *autoState) upcoming(n int) []AutoEvent {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := time.Now().Unix()
	var out []AutoEvent
	for _, e := range a.f.Events {
		if e.At+3600 > now {
			out = append(out, e)
		}
		if len(out) >= n {
			break
		}
	}
	return out
}

// plannedNear: is t close to a planned slot's wake time (slots wake the PC 15 min early)?
func (a *autoState) plannedNear(t time.Time) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, e := range a.f.Events {
		// woken by our timer, by the phone's backup Wake-on-LAN (up to ~20 min early) or a bit late
		if t.Unix() > e.At-25*60 && t.Unix() < e.At+5*60 {
			return true
		}
	}
	return false
}

const autoLeadSec = 15 * 60 // the PC wakes 15 minutes before a slot

func (a *autoState) addReport(r AutoReport) {
	a.mu.Lock()
	if e, ok := a.slotForLocked(time.Unix(r.Time, 0)); ok {
		r.Slot = e.At
	}
	a.f.Reports = append([]AutoReport{r}, a.f.Reports...)
	if len(a.f.Reports) > 150 {
		a.f.Reports = a.f.Reports[:150]
	}
	a.saveLocked()
	a.mu.Unlock()
	prio := 3
	icon := "white_check_mark"
	if r.Status == "fail" {
		prio, icon = 4, "x"
	}
	short := r.Message
	if len([]rune(short)) > 120 {
		short = string([]rune(short)[:120]) + "…"
	}
	act("report", "%s: %s", r.Task, short)
	ntfyPublish("AutoBro · "+r.Task, r.Message, prio, icon, "autobro")
	// A report means the job of that slot is done: put the PC back to sleep right away.
	if e, ok := a.slotFor(time.Unix(r.Time, 0)); ok {
		go a.finish(e)
	}
}

// slotFor finds the planned slot that a report at time t belongs to.
func (a *autoState) slotFor(t time.Time) (AutoEvent, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.slotForLocked(t)
}

func (a *autoState) slotForLocked(t time.Time) (AutoEvent, bool) {
	for _, e := range a.f.Events {
		if t.Unix() >= e.At-25*60 && t.Unix() <= e.At+90*60 {
			return e, true
		}
	}
	return AutoEvent{}, false
}

// finish: the job of slot e is done. Sleep again (2-minute warning) only if AutoBro woke the PC
// and nobody is using it; "Để PC bật" (SleepAfterMin = 0) keeps it on.
func (a *autoState) finish(e AutoEvent) {
	if e.SleepAfterMin <= 0 || !a.once(e.At*10+2) {
		return
	}
	if autoWokeAt.IsZero() {
		act("auto", "%s xong · PC đã bật sẵn từ trước nên vẫn để bật", e.Label)
		return
	}
	autoWokeAt = time.Time{}
	if userPresent() {
		act("auto", "%s xong · bạn đang dùng máy nên PC vẫn để bật", e.Label)
		return
	}
	action := "sleep"
	if e.EndAction == "shutdown" {
		action = "shutdown"
	}
	sched.requestAction(action, 2, fmt.Sprintf("vì AutoBro đã xong (%s)", e.Label))
}

func (a *autoState) reports(n int) []AutoReport {
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.f.Reports) < n {
		n = len(a.f.Reports)
	}
	return append([]AutoReport(nil), a.f.Reports[:n]...)
}

// ensureApps opens Chrome and the Claude app on the user's desktop if they aren't running.
// quiet: someone is using the PC – start them minimized without taking focus.
func ensureApps(quiet ...bool) []string {
	q := len(quiet) > 0 && quiet[0]
	start := runInUserSession
	if q {
		start = runInUserSessionQuiet
	}
	var notes []string
	if consoleUser() == "" {
		return []string{"Chưa đăng nhập Windows"}
	}
	if !processRunning("chrome.exe") {
		if p := chromePath(); p == "" {
			notes = append(notes, "Không tìm thấy Chrome")
		} else if err := start(p); err != nil {
			notes = append(notes, "Không mở được Chrome: "+err.Error())
		} else {
			notes = append(notes, "Đã mở Chrome")
		}
	}
	if !processRunning("claude.exe") {
		if p, args := claudeLaunch(); p == "" {
			notes = append(notes, "Không tìm thấy app Claude")
		} else if err := start(p, args...); err != nil {
			notes = append(notes, "Không mở được Claude: "+err.Error())
		} else {
			notes = append(notes, "Đã mở app Claude")
		}
	}
	return notes
}

// maybeNap: after a cold boot for a night slot that is still far away, open the apps and go back to sleep;
// the Windows wake timer (WakeLeadMin before the slot) brings the PC back just in time.
func (a *autoState) maybeNap(now time.Time) {
	for _, e := range a.upcoming(3) {
		if !e.Nap {
			continue
		}
		wake := e.At - e.wakeLead()
		if now.Unix() < e.At-25*60 || now.Unix() > wake-3*60 {
			continue
		}
		// wait for the automatic sign-in, then get the apps ready before sleeping
		for i := 0; i < 24 && consoleUser() == ""; i++ {
			time.Sleep(5 * time.Second)
		}
		if userPresent() {
			act("auto", "Bạn đang dùng máy nên PC không ngủ chờ %s", e.Label)
			return
		}
		ensureApps(true)
		time.Sleep(20 * time.Second)
		if time.Now().Unix() > wake-2*60 || userPresent() {
			return
		}
		act("auto", "Chờ %s: PC ngủ, tự dậy lúc %s", e.Label, time.Unix(wake, 0).Format("15:04"))
		stats.save()
		if err := doPower("sleep"); err != nil {
			logf("Không cho PC ngủ chờ được: %v", err)
		}
		return
	}
}

// nextSlot answers the Claude task "is there an AutoBro slot right now?" (loopback only).
func (a *autoState) nextSlot(now time.Time) (AutoEvent, bool) {
	for _, e := range a.upcoming(5) {
		if now.Unix() > e.At-20*60 && now.Unix() < e.At+30*60 {
			return e, true
		}
	}
	return AutoEvent{}, false
}

const testLabel = "Chạy thử"

// quietHours: 22:00–07:00. A night-time AutoBro wake keeps the monitor dark so nobody is woken up.
func quietHours(t time.Time) bool { return t.Hour() >= 22 || t.Hour() < 7 }

// keepScreenDark turns the monitor off now and again a bit later (Chrome/Claude starting can light it up).
func keepScreenDark() {
	for _, d := range []time.Duration{0, 20 * time.Second, 90 * time.Second} {
		time.Sleep(d)
		if consoleUser() == "" || userPresent() {
			continue
		}
		monitorOffInUser()
	}
	act("auto", "Ban đêm: giữ màn hình tắt trong lúc AutoBro làm việc")
}

// reportTest checks each link of the chain and sends the result to the phone.
func (a *autoState) reportTest(e AutoEvent) {
	mark := func(ok bool) string {
		if ok {
			return "✓"
		}
		return "✗"
	}
	woke := !autoWokeAt.IsZero()
	user := consoleUser()
	chrome := processRunning("chrome.exe")
	claude := processRunning("claude.exe")
	lines := []string{
		mark(woke) + " PC tự thức dậy" + map[bool]string{true: " lúc " + autoWokeAt.Format("15:04"), false: " (PC không ngủ, hoặc thức vì lý do khác)"}[woke],
		mark(user != "") + " Đã vào Windows" + map[bool]string{true: " (" + user + ")", false: ""}[user != ""],
		mark(chrome) + " Chrome đang mở",
		mark(claude) + " App Claude đang mở",
	}
	if woke {
		lines = append(lines, "→ Xong: PC sẽ ngủ lại sau 2 phút (báo trên điện thoại)")
	}
	status := "ok"
	if !(woke && user != "" && chrome && claude) {
		status = "fail"
	}
	a.addReport(AutoReport{Time: time.Now().Unix(), Task: "Chạy thử", Status: status, Message: strings.Join(lines, "\n")})
}

// loop: before each slot make sure apps are up; after it, put the PC back to sleep if AutoBro woke it.
func (a *autoState) start() {
	a.load()
	a.mu.Lock()
	evs := append([]AutoEvent(nil), a.f.Events...)
	a.mu.Unlock()
	_ = applyAutoWakeTask(evs)
	go func() {
		for {
			a.tick(time.Now())
			time.Sleep(30 * time.Second)
		}
	}()
}

var autoWokeAt time.Time // set when the PC wakes/boots close to a planned slot

func (a *autoState) noteWake(t time.Time) {
	if a.plannedNear(t) {
		autoWokeAt = t
		act("auto", "PC thức dậy cho AutoBro")
	}
}

func (a *autoState) tick(now time.Time) {
	for _, e := range a.upcoming(5) {
		lead := time.Unix(e.At, 0).Sub(now)
		// 10 → 0 minutes before the slot: apps must be running.
		// Keep trying every tick until someone is signed in to Windows (auto sign-in after a cold boot takes a moment).
		if lead < 10*time.Minute && lead > -5*time.Minute && consoleUser() != "" && a.once(e.At*10+1) {
			quiet := userPresent()
			if !quiet && !autoWokeAt.IsZero() && quietHours(now) {
				defer func() { go keepScreenDark() }()
			}
			if notes := ensureApps(quiet); len(notes) > 0 {
				if quiet {
					act("auto", "Chuẩn bị %s (bạn đang dùng máy, mở nền): %s", e.Label, strings.Join(notes, ", "))
				} else {
					act("auto", "Chuẩn bị %s: %s", e.Label, strings.Join(notes, ", "))
				}
			}
		}
		// Test run: at the slot, report what actually happened.
		if strings.HasPrefix(e.Label, testLabel) && lead <= 0 && lead > -5*time.Minute && a.once(e.At*10+3) {
			go a.reportTest(e)
		}
		// No report came: fall back to "sleep after N minutes".
		if e.SleepAfterMin > 0 && now.Unix() > e.At+int64(e.SleepAfterMin*60) && now.Unix() < e.At+int64(e.SleepAfterMin*60)+600 {
			go a.finish(e)
		}
	}
}
