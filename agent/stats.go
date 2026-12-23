package main

import (
	"encoding/json"
	"os"
	"sort"
	"sync"
	"time"
)

// Segment is one continuous stretch while the agent was alive (boot or wake -> last heartbeat).
type Segment struct {
	Start time.Time `json:"start"`
	Last  time.Time `json:"last"`
}

type DayStat struct {
	Rx uint64 `json:"rx"`
	Tx uint64 `json:"tx"`
}

type State struct {
	Days     map[string]*DayStat `json:"days"`
	Segments []Segment           `json:"segments"`
}

type sample struct {
	T  int64   `json:"t"`
	Rx float64 `json:"rx"` // bytes per second
	Tx float64 `json:"tx"`
}

type liveStats struct {
	mu          sync.RWMutex
	state       State
	iface       *netIface
	cpu         float64
	memTotal    uint64
	memUsed     uint64
	rxBps       float64
	txBps       float64
	rxTotal     uint64
	txTotal     uint64
	linkMbps    uint64
	samples     []sample
	lastCounter ifCounters
	lastCPU     cpuTimes
	lastTick    time.Time
	haveCounter bool
	dirty       bool
}

var stats = &liveStats{}

const (
	sampleEvery   = 5 * time.Second
	keepSamples   = 36 // 3 minutes of sparkline
	keepDays      = 60
	keepSegments  = 400
	sleepGapLimit = 45 * time.Second
)

func dayKey(t time.Time) string { return t.Local().Format("2006-01-02") }

func loadState() State {
	s := State{Days: map[string]*DayStat{}}
	b, err := os.ReadFile(statePath())
	if err == nil {
		_ = json.Unmarshal(b, &s)
	}
	if s.Days == nil {
		s.Days = map[string]*DayStat{}
	}
	return s
}

func (ls *liveStats) save() {
	ls.mu.Lock()
	if !ls.dirty {
		ls.mu.Unlock()
		return
	}
	// prune old days
	keys := make([]string, 0, len(ls.state.Days))
	for k := range ls.state.Days {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for len(keys) > keepDays {
		delete(ls.state.Days, keys[0])
		keys = keys[1:]
	}
	if n := len(ls.state.Segments); n > keepSegments {
		ls.state.Segments = ls.state.Segments[n-keepSegments:]
	}
	b, _ := json.Marshal(ls.state)
	ls.dirty = false
	ls.mu.Unlock()
	tmp := statePath() + ".tmp"
	if os.WriteFile(tmp, b, 0o644) == nil {
		_ = os.Rename(tmp, statePath())
	}
}

func (ls *liveStats) start() {
	ls.mu.Lock()
	ls.state = loadState()
	now := time.Now()
	bootAt := now.Add(-uptime())
	// A segment starting at boot (or continuing one if the agent was just restarted).
	n := len(ls.state.Segments)
	if n > 0 && ls.state.Segments[n-1].Start.After(bootAt.Add(-time.Minute)) && now.Sub(ls.state.Segments[n-1].Last) < 2*time.Minute {
		ls.state.Segments[n-1].Last = now
	} else {
		ls.state.Segments = append(ls.state.Segments, Segment{Start: bootAt, Last: now})
	}
	ls.dirty = true
	ls.mu.Unlock()

	go ls.loop()
	go func() {
		for range time.Tick(30 * time.Second) {
			ls.save()
		}
	}()
}

func (ls *liveStats) loop() {
	t := time.NewTicker(sampleEvery)
	defer t.Stop()
	ls.tick()
	for range t.C {
		ls.tick()
	}
}

func (ls *liveStats) tick() {
	now := time.Now()

	// Interface may change (cable re-plugged, DHCP); refresh occasionally.
	ls.mu.RLock()
	it := ls.iface
	ls.mu.RUnlock()
	if it == nil || now.Second()%60 < 5 {
		if f, err := findLANInterface(); err == nil {
			if it == nil || f.Index != it.Index {
				ls.mu.Lock()
				ls.haveCounter = false
				ls.mu.Unlock()
			}
			it = f
		}
	}

	var cnt ifCounters
	var cntErr error = os.ErrNotExist
	if it != nil {
		cnt, cntErr = readCounters(it)
	}
	cpu, cpuErr := readCPU()
	memTotal, memUsed, _ := readMemory()

	ls.mu.Lock()
	defer ls.mu.Unlock()
	ls.iface = it
	ls.memTotal, ls.memUsed = memTotal, memUsed

	gap := now.Sub(ls.lastTick)
	resumed := !ls.lastTick.IsZero() && gap > sleepGapLimit

	if cpuErr == nil {
		if !ls.lastTick.IsZero() && !resumed {
			ls.cpu = cpuPercent(ls.lastCPU, cpu)
		}
		ls.lastCPU = cpu
	}

	if cntErr == nil {
		if ls.haveCounter && !resumed && cnt.Rx >= ls.lastCounter.Rx && cnt.Tx >= ls.lastCounter.Tx {
			drx, dtx := cnt.Rx-ls.lastCounter.Rx, cnt.Tx-ls.lastCounter.Tx
			secs := gap.Seconds()
			ls.rxBps, ls.txBps = float64(drx)/secs, float64(dtx)/secs
			d := ls.state.Days[dayKey(now)]
			if d == nil {
				d = &DayStat{}
				ls.state.Days[dayKey(now)] = d
			}
			d.Rx += drx
			d.Tx += dtx
			ls.dirty = true
		} else {
			ls.rxBps, ls.txBps = 0, 0
		}
		ls.lastCounter = cnt
		ls.haveCounter = true
		ls.rxTotal, ls.txTotal = cnt.Rx, cnt.Tx
		ls.linkMbps = cnt.LinkSpeedBits / 1_000_000
		ls.samples = append(ls.samples, sample{T: now.Unix(), Rx: ls.rxBps, Tx: ls.txBps})
		if len(ls.samples) > keepSamples {
			ls.samples = ls.samples[len(ls.samples)-keepSamples:]
		}
	}

	// Heartbeat / sleep detection: a big wall-clock gap means the PC was asleep.
	n := len(ls.state.Segments)
	if resumed || n == 0 {
		ls.state.Segments = append(ls.state.Segments, Segment{Start: now, Last: now})
		ls.samples = nil
		logf("Phát hiện PC vừa thức dậy (khoảng trống %s)", gap.Round(time.Second))
		if resumed {
			go onResume()
		}
	} else {
		ls.state.Segments[n-1].Last = now
	}
	ls.dirty = true
	ls.lastTick = now
}

type statusResp struct {
	Name         string         `json:"name"`
	Version      string         `json:"version"`
	OS           string         `json:"os,omitempty"`
	ServerTime   int64          `json:"serverTime"`
	BootTime     int64          `json:"bootTime"`
	SessionStart int64          `json:"sessionStart"`
	UptimeSec    int64          `json:"uptimeSec"`
	CPUPercent   float64        `json:"cpuPercent"`
	MemTotal     uint64         `json:"memTotal"`
	MemUsed      uint64         `json:"memUsed"`
	Iface        string         `json:"iface"`
	IP           string         `json:"ip"`
	MAC          string         `json:"mac"`
	LinkMbps     uint64         `json:"linkMbps"`
	RxBps        float64        `json:"rxBps"`
	TxBps        float64        `json:"txBps"`
	RxTotal      uint64         `json:"rxTotal"`
	TxTotal      uint64         `json:"txTotal"`
	TodayRx      uint64         `json:"todayRx"`
	TodayTx      uint64         `json:"todayTx"`
	Samples      []sample       `json:"samples"`
	Schedule     scheduleStatus `json:"schedule"`
	PublicIP     string         `json:"publicIp,omitempty"`
	DDNSOK       *bool          `json:"ddnsOk,omitempty"`
}

func (ls *liveStats) status(name string) statusResp {
	ls.mu.RLock()
	defer ls.mu.RUnlock()
	now := time.Now()
	up := uptime()
	r := statusResp{
		Name:       name,
		Version:    appVersion,
		OS:         osName(),
		ServerTime: now.Unix(),
		BootTime:   now.Add(-up).Unix(),
		UptimeSec:  int64(up.Seconds()),
		CPUPercent: ls.cpu,
		MemTotal:   ls.memTotal,
		MemUsed:    ls.memUsed,
		LinkMbps:   ls.linkMbps,
		RxBps:      ls.rxBps,
		TxBps:      ls.txBps,
		RxTotal:    ls.rxTotal,
		TxTotal:    ls.txTotal,
		Samples:    append([]sample(nil), ls.samples...),
		Schedule:   sched.status(),
	}
	if n := len(ls.state.Segments); n > 0 {
		r.SessionStart = ls.state.Segments[n-1].Start.Unix()
	}
	if ls.iface != nil {
		r.Iface = ls.iface.Name
		r.IP = ls.iface.IPv4.String()
		r.MAC = ls.iface.MAC.String()
	}
	if d := ls.state.Days[dayKey(now)]; d != nil {
		r.TodayRx, r.TodayTx = d.Rx, d.Tx
	}
	return r
}

func (ls *liveStats) segments() []Segment {
	ls.mu.RLock()
	defer ls.mu.RUnlock()
	return append([]Segment(nil), ls.state.Segments...)
}

func (ls *liveStats) days() map[string]DayStat {
	ls.mu.RLock()
	defer ls.mu.RUnlock()
	m := make(map[string]DayStat, len(ls.state.Days))
	for k, v := range ls.state.Days {
		m[k] = *v
	}
	return m
}
