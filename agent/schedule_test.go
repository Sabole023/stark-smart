package main

import (
	"testing"
	"time"
)

func TestScheduleWindows(t *testing.T) {
	loc := time.FixedZone("ICT", 7*3600)
	s := defaultSchedule()
	s.Enabled = true
	// Mon–Fri 08:00–23:00 (default); Saturday overnight 22:00–02:00; Sunday off.
	s.Days[5] = DaySched{On: true, Start: "22:00", End: "02:00"}
	at := func(y, m, d, hh, mm int) time.Time { return time.Date(y, time.Month(m), d, hh, mm, 0, 0, loc) }

	// 2026-12-21 is a Monday.
	if !s.InWindow(at(2026, 12, 21, 9, 0)) || s.InWindow(at(2026, 12, 21, 23, 30)) || s.InWindow(at(2026, 12, 21, 7, 59)) {
		t.Fatal("weekday window wrong")
	}
	// Saturday 26th 23:00 in window, Sunday 27th 01:30 still in Saturday's overnight window, 02:30 not.
	if !s.InWindow(at(2026, 12, 26, 23, 0)) || !s.InWindow(at(2026, 12, 27, 1, 30)) || s.InWindow(at(2026, 12, 27, 2, 30)) {
		t.Fatal("overnight window wrong")
	}
	if ns, ok := s.NextStart(at(2026, 12, 25, 23, 30)); !ok || !ns.Equal(at(2026, 12, 26, 22, 0)) {
		t.Fatalf("next start after Fri night: %v", ns)
	}
	if ns, ok := s.NextStart(at(2026, 12, 27, 3, 0)); !ok || !ns.Equal(at(2026, 12, 28, 8, 0)) {
		t.Fatalf("next start after Sunday: %v", ns)
	}
	if ne, ok := s.NextEnd(at(2026, 12, 27, 1, 0)); !ok || !ne.Equal(at(2026, 12, 27, 2, 0)) {
		t.Fatalf("next end overnight: %v", ne)
	}
	if en, ok := s.JustEnded(at(2026, 12, 21, 23, 1), 3*time.Minute); !ok || !en.Equal(at(2026, 12, 21, 23, 0)) {
		t.Fatalf("just ended: %v %v", en, ok)
	}
	if _, ok := s.JustEnded(at(2026, 12, 21, 23, 10), 3*time.Minute); ok {
		t.Fatal("should not be 'just ended' 10 min later")
	}
	bad := s
	bad.Days[0].Start = "25:00"
	if bad.validate() == nil {
		t.Fatal("validate should reject 25:00")
	}
}

func TestNoEndHasNoEnd(t *testing.T) {
	s := defaultSchedule()
	s.Enabled, s.NoEnd = true, true
	now := time.Date(2026, 12, 21, 12, 0, 0, 0, time.Local) // a Monday
	if _, ok := s.NextEnd(now); ok {
		t.Fatal("NoEnd schedule must not have an end")
	}
	if _, ok := s.NextStart(now); !ok {
		t.Fatal("NoEnd schedule still starts")
	}
}
