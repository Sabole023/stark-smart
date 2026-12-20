package main

import (
	"testing"
	"time"
)

func TestBuildSessions(t *testing.T) {
	base := time.Date(2026, 12, 18, 8, 0, 0, 0, time.UTC)
	at := func(h, m int) time.Time { return base.Add(time.Duration(h)*time.Hour + time.Duration(m)*time.Minute) }
	evs := []ev{
		{t: at(0, 0), kind: "boot"},
		{t: at(2, 0), kind: "sleep"},
		{t: at(3, 0), kind: "wake"},
		{t: at(5, 0), kind: "initiate", extra: "restart"},
		{t: at(5, 0), kind: "shutdown"},
		{t: at(5, 1), kind: "boot"},
		// power loss: no shutdown event, then boot
		{t: at(9, 0), kind: "crash"},
		{t: at(9, 0), kind: "boot"},
	}
	segs := []Segment{{Start: at(5, 1), Last: at(7, 30)}}
	now := at(10, 0)
	ss := buildSessions(evs, segs, now)
	if len(ss) != 4 {
		t.Fatalf("want 4 sessions, got %d: %+v", len(ss), ss)
	}
	want := []string{"sleep", "restart", "unexpected", "running"}
	for i, k := range want {
		if ss[i].EndKind != k {
			t.Fatalf("session %d: want %s got %+v", i, k, ss[i])
		}
	}
	if ss[2].End != at(7, 30).Unix() || !ss[2].EndApprox {
		t.Fatalf("unexpected end should use heartbeat: %+v", ss[2])
	}
	if ss[1].StartKind != "wake" || ss[1].DurationSec != 7200 {
		t.Fatalf("wake session wrong: %+v", ss[1])
	}
}
