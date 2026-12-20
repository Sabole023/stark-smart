package main

import (
	"encoding/xml"
	"fmt"
	"os/exec"
	"sort"
	"strings"
	"time"
)

// Session is one period the PC was on (from boot or wake, until shutdown/sleep/etc.).
type Session struct {
	Start       int64  `json:"start"`
	End         int64  `json:"end"` // 0 = still running
	DurationSec int64  `json:"durationSec"`
	StartKind   string `json:"startKind"` // boot | wake
	EndKind     string `json:"endKind"`   // shutdown | restart | sleep | unexpected | running
	EndApprox   bool   `json:"endApprox,omitempty"`
}

type evXML struct {
	System struct {
		Provider struct {
			Name string `xml:"Name,attr"`
		} `xml:"Provider"`
		EventID     int `xml:"EventID"`
		TimeCreated struct {
			SystemTime string `xml:"SystemTime,attr"`
		} `xml:"TimeCreated"`
	} `xml:"System"`
	EventData struct {
		Data []struct {
			Name  string `xml:"Name,attr"`
			Value string `xml:",chardata"`
		} `xml:"Data"`
	} `xml:"EventData"`
}

type evRoot struct {
	Events []evXML `xml:"Event"`
}

type ev struct {
	t     time.Time
	kind  string // boot, shutdown, sleep, wake, crash, initiate
	extra string
}

func (e evXML) data(name string) string {
	for _, d := range e.EventData.Data {
		if d.Name == name {
			return strings.TrimSpace(d.Value)
		}
	}
	return ""
}

func parseTime(s string) (time.Time, bool) {
	for _, l := range []string{time.RFC3339Nano, "2006-01-02T15:04:05.0000000Z", "2006-01-02T15:04:05.999999999Z07:00"} {
		if t, err := time.Parse(l, s); err == nil {
			return t, true
		}
	}
	return time.Time{}, false
}

func queryEvents(days int) ([]ev, error) {
	ms := int64(days) * 24 * 3600 * 1000
	q := fmt.Sprintf(`*[System[TimeCreated[timediff(@SystemTime) <= %d] and (`+
		`(Provider[@Name='Microsoft-Windows-Kernel-General'] and (EventID=12 or EventID=13)) or `+
		`(Provider[@Name='Microsoft-Windows-Kernel-Power'] and (EventID=42 or EventID=41)) or `+
		`(Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and EventID=1) or `+
		`(Provider[@Name='User32'] and EventID=1074))]]`, ms)
	out, err := hideWindow(exec.Command("wevtutil", "qe", "System", "/q:"+q, "/f:xml", "/e:Events")).Output()
	if err != nil {
		return nil, fmt.Errorf("wevtutil: %w", err)
	}
	var root evRoot
	if err := xml.Unmarshal(out, &root); err != nil {
		return nil, fmt.Errorf("xml: %w", err)
	}
	var res []ev
	for _, e := range root.Events {
		t, ok := parseTime(e.System.TimeCreated.SystemTime)
		if !ok {
			continue
		}
		p, id := e.System.Provider.Name, e.System.EventID
		switch {
		case p == "Microsoft-Windows-Kernel-General" && id == 12:
			if st, ok := parseTime(e.data("StartTime")); ok && st.Before(t) && t.Sub(st) < 10*time.Minute {
				t = st
			}
			res = append(res, ev{t: t, kind: "boot"})
		case p == "Microsoft-Windows-Kernel-General" && id == 13:
			res = append(res, ev{t: t, kind: "shutdown"})
		case p == "Microsoft-Windows-Kernel-Power" && id == 42:
			res = append(res, ev{t: t, kind: "sleep"})
		case p == "Microsoft-Windows-Kernel-Power" && id == 41:
			res = append(res, ev{t: t, kind: "crash"})
		case p == "Microsoft-Windows-Power-Troubleshooter" && id == 1:
			wt := t
			if w, ok := parseTime(e.data("WakeTime")); ok {
				wt = w
			}
			st, _ := parseTime(e.data("SleepTime"))
			res = append(res, ev{t: wt, kind: "wake", extra: st.Format(time.RFC3339)})
		case p == "User32" && id == 1074:
			// param5 is the shutdown type: "restart" / "power off" (localized on some systems)
			typ := strings.ToLower(e.data("param5"))
			res = append(res, ev{t: t, kind: "initiate", extra: typ})
		}
	}
	sort.SliceStable(res, func(i, j int) bool { return res[i].t.Before(res[j].t) })
	return res, nil
}

// lastAliveIn returns the last heartbeat recorded by the agent within [from, to).
func lastAliveIn(segs []Segment, from, to time.Time) (time.Time, bool) {
	var best time.Time
	for _, s := range segs {
		if s.Last.Before(from) || !s.Last.Before(to) {
			continue
		}
		if s.Last.After(best) {
			best = s.Last
		}
	}
	return best, !best.IsZero()
}

func buildSessions(events []ev, segs []Segment, now time.Time) []Session {
	var out []Session
	var cur *Session
	pendingRestart := false

	closeCur := func(end time.Time, kind string, approx bool) {
		if cur == nil {
			return
		}
		if end.Before(time.Unix(cur.Start, 0)) {
			end = time.Unix(cur.Start, 0)
		}
		cur.End = end.Unix()
		cur.EndKind = kind
		cur.EndApprox = approx
		cur.DurationSec = cur.End - cur.Start
		out = append(out, *cur)
		cur = nil
	}

	for _, e := range events {
		switch e.kind {
		case "initiate":
			pendingRestart = strings.Contains(e.extra, "restart") || strings.Contains(e.extra, "khởi động lại")
		case "shutdown":
			if pendingRestart {
				closeCur(e.t, "restart", false)
			} else {
				closeCur(e.t, "shutdown", false)
			}
			pendingRestart = false
		case "sleep":
			closeCur(e.t, "sleep", false)
		case "boot", "wake":
			if cur != nil {
				// Previous session never ended cleanly (power loss, crash, or sleep not logged).
				if last, ok := lastAliveIn(segs, time.Unix(cur.Start, 0), e.t); ok {
					closeCur(last, "unexpected", true)
				} else {
					closeCur(time.Unix(cur.Start, 0), "unexpected", true)
				}
			}
			cur = &Session{Start: e.t.Unix(), StartKind: e.kind}
			pendingRestart = false
		}
	}
	if cur != nil {
		cur.EndKind = "running"
		cur.DurationSec = now.Unix() - cur.Start
		out = append(out, *cur)
	}
	return out
}

// sessionsFromSegments is the fallback when the event log can't be read.
func sessionsFromSegments(segs []Segment, now time.Time) []Session {
	var out []Session
	for i, s := range segs {
		ss := Session{Start: s.Start.Unix(), StartKind: "boot", End: s.Last.Unix(), EndKind: "unknown", EndApprox: true}
		if i == len(segs)-1 && now.Sub(s.Last) < 2*time.Minute {
			ss.End = 0
			ss.EndKind = "running"
			ss.DurationSec = now.Unix() - ss.Start
		} else {
			ss.DurationSec = ss.End - ss.Start
		}
		out = append(out, ss)
	}
	return out
}

type dayResp struct {
	Date  string `json:"date"`
	Rx    uint64 `json:"rx"`
	Tx    uint64 `json:"tx"`
	OnSec int64  `json:"onSec"`
}

type historyResp struct {
	Source   string    `json:"source"`
	Sessions []Session `json:"sessions"`
	Days     []dayResp `json:"days"`
}

func buildHistory(days int) historyResp {
	now := time.Now()
	segs := stats.segments()
	var r historyResp
	if evs, err := queryEvents(days); err == nil && len(evs) > 0 {
		r.Source = "eventlog"
		r.Sessions = buildSessions(evs, segs, now)
	} else {
		if err != nil {
			logf("Không đọc được Event Log: %v", err)
		}
		r.Source = "agent"
		r.Sessions = sessionsFromSegments(segs, now)
	}
	// newest first
	sort.Slice(r.Sessions, func(i, j int) bool { return r.Sessions[i].Start > r.Sessions[j].Start })

	// Per-day on-time (split sessions across midnight) + traffic.
	on := map[string]int64{}
	for _, s := range r.Sessions {
		st := time.Unix(s.Start, 0).Local()
		en := now
		if s.End != 0 {
			en = time.Unix(s.End, 0)
		}
		for st.Before(en) {
			next := time.Date(st.Year(), st.Month(), st.Day()+1, 0, 0, 0, 0, time.Local)
			seg := en
			if next.Before(en) {
				seg = next
			}
			on[dayKey(st)] += int64(seg.Sub(st).Seconds())
			st = next
		}
	}
	traffic := stats.days()
	for i := 0; i < days; i++ {
		d := now.AddDate(0, 0, -i)
		k := dayKey(d)
		t := traffic[k]
		if t.Rx == 0 && t.Tx == 0 && on[k] == 0 {
			continue
		}
		r.Days = append(r.Days, dayResp{Date: k, Rx: t.Rx, Tx: t.Tx, OnSec: on[k]})
	}
	cutoff := now.AddDate(0, 0, -days).Unix()
	filtered := r.Sessions[:0]
	for _, s := range r.Sessions {
		if s.End == 0 || s.End >= cutoff {
			filtered = append(filtered, s)
		}
	}
	r.Sessions = filtered
	return r
}
