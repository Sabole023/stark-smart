package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// DaySched is one weekday's window. End <= Start means the window runs past midnight.
type DaySched struct {
	On    bool   `json:"on"`
	Start string `json:"start"` // "HH:MM"
	End   string `json:"end"`
}

// Schedule is edited in the phone app and enforced here.
//
//	mode "schedule": (optionally) wake at start, then sleep/shut down at end.
//	mode "restrict": the PC may only be on inside the windows; outside them it is put to sleep/shut down.
type Schedule struct {
	Enabled     bool        `json:"enabled"`
	Mode        string      `json:"mode"`
	AutoOn      bool        `json:"autoOn"`
	EndAction   string      `json:"endAction"` // sleep | shutdown
	WarnMinutes int         `json:"warnMinutes"`
	KeepAwake   bool        `json:"keepAwake"`
	NoEnd       bool        `json:"noEnd"` // only switch the PC on at the start; never sleep/shut down at the end
	Days        [7]DaySched `json:"days"`  // 0 = Monday … 6 = Sunday
	UpdatedAt   int64       `json:"updatedAt"`
}

var hhmm = regexp.MustCompile(`^([01]\d|2[0-3]):[0-5]\d$`)

func defaultSchedule() Schedule {
	s := Schedule{Mode: "schedule", AutoOn: true, EndAction: "sleep", WarnMinutes: 2, KeepAwake: true}
	for i := range s.Days {
		s.Days[i] = DaySched{On: i < 5, Start: "08:00", End: "23:00"}
	}
	return s
}

func (s *Schedule) validate() error {
	if s.Mode != "schedule" && s.Mode != "restrict" {
		return fmt.Errorf("chế độ không hợp lệ")
	}
	if s.EndAction != "sleep" && s.EndAction != "shutdown" {
		return fmt.Errorf("hành động kết thúc không hợp lệ")
	}
	if s.WarnMinutes < 0 || s.WarnMinutes > 30 {
		return fmt.Errorf("thời gian báo trước không hợp lệ")
	}
	for i, d := range s.Days {
		if !hhmm.MatchString(d.Start) || !hhmm.MatchString(d.End) {
			return fmt.Errorf("giờ của ngày %d không hợp lệ", i+1)
		}
	}
	return nil
}

func dayIndex(t time.Time) int { return (int(t.Weekday()) + 6) % 7 }

func clock(day time.Time, s string) time.Time {
	var h, m int
	fmt.Sscanf(s, "%d:%d", &h, &m)
	return time.Date(day.Year(), day.Month(), day.Day(), h, m, 0, 0, day.Location())
}

// window returns the window that starts on the calendar day of `day`.
func (s Schedule) window(day time.Time) (start, end time.Time, ok bool) {
	d := s.Days[dayIndex(day)]
	if !d.On {
		return
	}
	start = clock(day, d.Start)
	end = clock(day, d.End)
	if !end.After(start) {
		end = end.Add(24 * time.Hour)
	}
	return start, end, true
}

func midnight(t time.Time) time.Time {
	return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, t.Location())
}

// InWindow reports whether t falls inside today's window or yesterday's overnight window.
func (s Schedule) InWindow(t time.Time) bool {
	for _, back := range []int{0, -1} {
		if st, en, ok := s.window(midnight(t).AddDate(0, 0, back)); ok && !t.Before(st) && t.Before(en) {
			return true
		}
	}
	return false
}

// NextStart is the first window start strictly after t.
func (s Schedule) NextStart(t time.Time) (time.Time, bool) {
	for i := 0; i < 8; i++ {
		if st, _, ok := s.window(midnight(t).AddDate(0, 0, i)); ok && st.After(t) {
			return st, true
		}
	}
	return time.Time{}, false
}

// NextEnd is the first window end strictly after t.
func (s Schedule) NextEnd(t time.Time) (time.Time, bool) {
	if s.NoEnd && s.Mode == "schedule" {
		return time.Time{}, false
	}
	for i := -1; i < 8; i++ {
		if _, en, ok := s.window(midnight(t).AddDate(0, 0, i)); ok && en.After(t) {
			return en, true
		}
	}
	return time.Time{}, false
}

// JustEnded returns a window end in (t-grace, t], if any.
func (s Schedule) JustEnded(t time.Time, grace time.Duration) (time.Time, bool) {
	for _, back := range []int{0, -1} {
		if _, en, ok := s.window(midnight(t).AddDate(0, 0, back)); ok && !en.After(t) && t.Sub(en) < grace {
			return en, true
		}
	}
	return time.Time{}, false
}

// ---------------------------------------------------------------- runtime

type pendingAction struct {
	Action string    `json:"action"`
	At     time.Time `json:"at"`
	Why    string    `json:"why"`
	Warn   int       `json:"warn"`
	id     int
	cmd    chan string // "now" | "cancel" | "snooze:<minutes>" from the phone or the app
}

type scheduler struct {
	mu          sync.Mutex
	s           Schedule
	pending     *pendingAction
	nextID      int
	snoozeUntil time.Time
	handledEnd  map[int64]bool
}

var sched = &scheduler{handledEnd: map[int64]bool{}}

func schedulePath() string { return filepath.Join(dataDir(), "schedule.json") }

func loadSchedule() Schedule {
	s := defaultSchedule()
	if b, err := os.ReadFile(schedulePath()); err == nil {
		_ = json.Unmarshal(b, &s)
	}
	return s
}

func (sc *scheduler) get() Schedule {
	sc.mu.Lock()
	defer sc.mu.Unlock()
	return sc.s
}

func (sc *scheduler) set(s Schedule) error {
	if err := s.validate(); err != nil {
		return err
	}
	s.UpdatedAt = time.Now().Unix()
	b, _ := json.MarshalIndent(s, "", "  ")
	if err := os.WriteFile(schedulePath(), b, 0o644); err != nil {
		return err
	}
	sc.mu.Lock()
	sc.s = s
	sc.pending = nil
	sc.snoozeUntil = time.Time{}
	sc.mu.Unlock()
	if err := applyWakeTask(s); err != nil {
		logf("Không đặt được hẹn giờ thức dậy: %v", err)
	}
	logf("Đã lưu lịch: bật=%v chế độ=%s kết thúc=%s", s.Enabled, s.Mode, s.EndAction)
	return nil
}

// snooze postpones a pending/coming action. skip=true: keep the PC on (skip this end).
func (sc *scheduler) snooze(minutes int, skip bool) time.Time {
	until := time.Now().Add(time.Duration(minutes) * time.Minute)
	op := fmt.Sprintf("snooze:%d", minutes)
	if skip {
		op = "cancel"
	}
	if sc.command(op) {
		return until
	}
	// Nothing pending yet: just hold off the restrict mode for a while.
	sc.mu.Lock()
	defer sc.mu.Unlock()
	if skip {
		if ns, ok := sc.s.NextStart(time.Now()); ok {
			until = ns
		}
	}
	sc.snoozeUntil = until
	logf("Hoãn lịch tới %s", until.Format("15:04"))
	return until
}

// command forwards an answer (from the phone, the app or the PC dialog) to the pending action.
func (sc *scheduler) command(op string) bool {
	sc.mu.Lock()
	p := sc.pending
	sc.mu.Unlock()
	if p == nil {
		return false
	}
	select {
	case p.cmd <- op:
	default:
	}
	return true
}

type scheduleStatus struct {
	Enabled     bool   `json:"enabled"`
	Mode        string `json:"mode"`
	PendingAct  string `json:"pendingAction,omitempty"`
	PendingAt   int64  `json:"pendingAt,omitempty"`
	PendingWhy  string `json:"pendingWhy,omitempty"`
	NextStart   int64  `json:"nextStart,omitempty"`
	NextEnd     int64  `json:"nextEnd,omitempty"`
	SnoozeUntil int64  `json:"snoozeUntil,omitempty"`
	InWindow    bool   `json:"inWindow"`
}

func (sc *scheduler) status() scheduleStatus {
	sc.mu.Lock()
	defer sc.mu.Unlock()
	now := time.Now()
	r := scheduleStatus{Enabled: sc.s.Enabled, Mode: sc.s.Mode, InWindow: sc.s.InWindow(now)}
	if sc.pending != nil {
		r.PendingAct, r.PendingAt, r.PendingWhy = sc.pending.Action, sc.pending.At.Unix(), sc.pending.Why
	}
	if t, ok := sc.s.NextStart(now); ok {
		r.NextStart = t.Unix()
	}
	if t, ok := sc.s.NextEnd(now); ok {
		r.NextEnd = t.Unix()
	}
	if sc.snoozeUntil.After(now) {
		r.SnoozeUntil = sc.snoozeUntil.Unix()
	}
	return r
}

func (sc *scheduler) start() {
	sc.mu.Lock()
	sc.s = loadSchedule()
	s := sc.s
	sc.mu.Unlock()
	if err := applyWakeTask(s); err != nil {
		logf("Không đặt được hẹn giờ thức dậy: %v", err)
	}
	go func() {
		for {
			sc.tick(time.Now())
			time.Sleep(15 * time.Second)
		}
	}()
}

func (sc *scheduler) tick(now time.Time) {
	sc.mu.Lock()
	s := sc.s
	if !s.Enabled {
		sc.pending = nil
		sc.mu.Unlock()
		setAwakeReason("schedule", false)
		return
	}
	setAwakeReason("schedule", s.Mode == "schedule" && s.KeepAwake && !s.NoEnd && s.InWindow(now))
	if now.Before(sc.snoozeUntil) || sc.pending != nil {
		sc.mu.Unlock()
		return
	}
	trigger := false
	switch s.Mode {
	case "schedule":
		if s.NoEnd {
			break
		}
		if en, ok := s.JustEnded(now, 3*time.Minute); ok && !sc.handledEnd[en.Unix()] {
			sc.handledEnd[en.Unix()] = true
			trigger = true
		}
	case "restrict":
		trigger = !s.InWindow(now)
	}
	if !trigger {
		sc.mu.Unlock()
		return
	}
	why := "theo lịch"
	if s.Mode == "restrict" {
		why = "vì đang ngoài khung giờ cho phép"
	}
	sc.nextID++
	p := &pendingAction{Action: s.EndAction, At: now.Add(time.Duration(s.WarnMinutes) * time.Minute), Why: why, Warn: s.WarnMinutes, id: sc.nextID, cmd: make(chan string, 4)}
	sc.pending = p
	sc.mu.Unlock()
	go sc.runPending(p)
}

// requestAction lets other features (AutoBro) put the PC to sleep with the same warning dialog.
func (sc *scheduler) requestAction(action string, warnMin int, why string) {
	sc.mu.Lock()
	if sc.pending != nil {
		sc.mu.Unlock()
		return
	}
	sc.nextID++
	p := &pendingAction{Action: action, At: time.Now().Add(time.Duration(warnMin) * time.Minute), Why: why, Warn: warnMin, id: sc.nextID, cmd: make(chan string, 4)}
	sc.pending = p
	sc.mu.Unlock()
	go sc.runPending(p)
}

func (sc *scheduler) stillPending(p *pendingAction) bool {
	sc.mu.Lock()
	defer sc.mu.Unlock()
	return sc.pending != nil && sc.pending.id == p.id
}

func verbOf(action string) string {
	if action == "shutdown" {
		return "tắt"
	}
	return "ngủ"
}

// runPending warns before sleeping/shutting down. The phone always gets a notification with buttons
// (Hoãn 15 phút / Ngủ ngay / Giữ máy bật); the PC shows a dialog only if someone is using it.
func (sc *scheduler) runPending(p *pendingAction) {
	verb := verbOf(p.Action)
	act("schedule", "PC sẽ %s lúc %s %s", verb, p.At.Format("15:04"), p.Why)
	started := time.Now()
	id := strconv.Itoa(p.id)
	upper := strings.ToUpper(verb[:1]) + verb[1:]
	go ntfyPublishActions(
		fmt.Sprintf("😴 PC sẽ %s lúc %s", verb, p.At.Format("15:04")),
		fmt.Sprintf("PC sẽ %s sau %d phút %s. Không bấm gì thì PC tự %s.", verb, p.Warn, p.Why, verb),
		4,
		[]map[string]any{
			ntfyAction("Hoãn 15 phút", "act "+id+" snooze:15"),
			ntfyAction(upper+" ngay", "act "+id+" now"),
			ntfyAction("Giữ máy bật", "act "+id+" cancel"),
		},
		"zzz",
	)

	dialog := make(chan int, 1)
	if wait := time.Until(p.At); wait > 5*time.Second && userPresent() {
		msg := fmt.Sprintf("Máy sẽ %s sau %d phút %s.\n\nOK: đồng ý   ·   Cancel: hoãn 30 phút", verb, p.Warn, p.Why)
		go func() { dialog <- showUserMessage("Stark Link", msg, int(wait.Seconds())) }()
	}

	stop := make(chan struct{})
	defer close(stop)
	go func() { // answers from the ntfy notification buttons
		t := time.NewTicker(5 * time.Second)
		defer t.Stop()
		for {
			select {
			case <-stop:
				return
			case <-t.C:
				for _, m := range phoneMessagesSince(started.Add(-5 * time.Second)) {
					if op, ok := strings.CutPrefix(m, "act "+id+" "); ok {
						select {
						case p.cmd <- op:
						default:
						}
						return
					}
				}
			}
		}
	}()

	timer := time.NewTimer(time.Until(p.At))
	defer timer.Stop()
wait:
	for {
		select {
		case <-timer.C:
			break wait
		case r := <-dialog:
			if r == msgCancel {
				sc.postpone(p, 30, "trên PC")
				return
			}
		case op := <-p.cmd:
			switch {
			case op == "now":
				break wait
			case op == "cancel":
				sc.drop(p)
				act("schedule", "Giữ PC bật (bỏ lần %s này)", verb)
				go ntfyPublish("👍 Giữ PC bật", "PC sẽ không "+verb+" lần này.", 2, "ok")
				return
			case strings.HasPrefix(op, "snooze"):
				n, _ := strconv.Atoi(strings.TrimPrefix(strings.TrimPrefix(op, "snooze"), ":"))
				if n <= 0 {
					n = 15
				}
				sc.postpone(p, n, "từ điện thoại")
				return
			}
		}
	}
	if !sc.stillPending(p) {
		logf("Lệnh %s đã được huỷ/hoãn", verb)
		return
	}
	sc.mu.Lock()
	sc.pending = nil
	sc.mu.Unlock()
	act("power", "PC %s %s", verb, p.Why)
	stats.save()
	if err := doPower(p.Action); err != nil {
		logf("Lệnh lịch %s lỗi: %v", p.Action, err)
	}
}

// drop forgets the pending action (if it is still p).
func (sc *scheduler) drop(p *pendingAction) bool {
	sc.mu.Lock()
	defer sc.mu.Unlock()
	if sc.pending == nil || sc.pending.id != p.id {
		return false
	}
	sc.pending = nil
	return true
}

// postpone drops p and asks again (with a 2-minute warning) after `minutes`.
func (sc *scheduler) postpone(p *pendingAction, minutes int, by string) {
	if !sc.drop(p) {
		return
	}
	verb := verbOf(p.Action)
	until := time.Now().Add(time.Duration(minutes) * time.Minute)
	sc.mu.Lock()
	sc.snoozeUntil = until
	sc.mu.Unlock()
	act("schedule", "Hoãn %s tới %s (%s)", verb, until.Format("15:04"), by)
	go ntfyPublish("⏰ Đã hoãn", fmt.Sprintf("PC sẽ %s lúc %s.", verb, until.Format("15:04")), 2, "alarm_clock")
	lead := time.Duration(minutes-2) * time.Minute
	if lead < 0 {
		lead = 0
	}
	time.AfterFunc(lead, func() { sc.requestAction(p.Action, 2, p.Why) })
}

// ---------------------------------------------------------------- keep-awake reasons

var (
	awakeMu      sync.Mutex
	awakeReasons = map[string]bool{}
)

func setAwakeReason(reason string, on bool) {
	awakeMu.Lock()
	changed := awakeReasons[reason] != on
	awakeReasons[reason] = on
	anyOn := false
	for _, v := range awakeReasons {
		anyOn = anyOn || v
	}
	awakeMu.Unlock()
	if changed {
		holdAwake(anyOn)
	}
}

// onResume is called when the agent notices the PC just woke up (WoL, wake timer or user).
// Windows puts a PC that woke "unattended" back to sleep after ~2 minutes; turning the
// display on and holding a short power request makes it count as a real wake.
func onResume() {
	now := time.Now()
	auto.noteWake(now)
	night := !autoWokeAt.IsZero() && quietHours(now)
	if !night {
		wakeDisplay()
	}
	go watchPowerOn("resume")
	go auto.maybeNap(now)
	if auto.plannedNear(now) {
		go func() {
			time.Sleep(30 * time.Second)
			ensureApps()
			if night {
				keepScreenDark()
			}
		}()
	}
	setAwakeReason("resume", true)
	time.AfterFunc(3*time.Minute, func() { setAwakeReason("resume", false) })
}
