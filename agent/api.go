package main

import (
	"crypto/subtle"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

type server struct {
	mu         sync.Mutex
	pairFails  int
	lastAction time.Time
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func errJSON(w http.ResponseWriter, code int, msg string) {
	writeJSON(w, code, map[string]string{"error": msg})
}

// Failed token attempts from outside the home network: 10 failures within 15 minutes block that address for 30 minutes.
var (
	failMu sync.Mutex
	fails  = map[string][]time.Time{}
	blocks = map[string]time.Time{}
)

func remoteIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func remoteBlocked(r *http.Request) bool {
	failMu.Lock()
	defer failMu.Unlock()
	until, ok := blocks[remoteIP(r)]
	return ok && time.Now().Before(until)
}

func remoteFailed(r *http.Request) {
	failMu.Lock()
	defer failMu.Unlock()
	ip := remoteIP(r)
	now := time.Now()
	var keep []time.Time
	for _, t := range fails[ip] {
		if now.Sub(t) < 15*time.Minute {
			keep = append(keep, t)
		}
	}
	keep = append(keep, now)
	fails[ip] = keep
	if len(keep) >= 10 {
		blocks[ip] = now.Add(30 * time.Minute)
		delete(fails, ip)
		logf("Chặn %s 30 phút vì thử sai mã quá nhiều", ip)
	}
	if len(fails) > 1000 { // keep memory bounded
		fails = map[string][]time.Time{}
	}
}

func remoteAllowed(r *http.Request, c *Config) bool {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return false
	}
	ip := net.ParseIP(host)
	if ip == nil {
		return false
	}
	if v4 := ip.To4(); v4 != nil {
		ip = v4
	}
	for _, n := range c.AllowedNets {
		if _, cidr, err := net.ParseCIDR(n); err == nil && cidr.Contains(ip) {
			return true
		}
	}
	return false
}

func (s *server) guard(auth bool, h func(http.ResponseWriter, *http.Request, *Config)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		c, err := loadConfig()
		if err != nil {
			errJSON(w, 500, "config lỗi")
			return
		}
		home := remoteAllowed(r, c)
		if !home {
			// From the internet: only when turned on, never pairing, always with the token.
			if !c.AllowInternet || !auth {
				logf("Từ chối kết nối từ %s", r.RemoteAddr)
				errJSON(w, 403, "không được phép")
				return
			}
			if remoteBlocked(r) {
				errJSON(w, 429, "thử sai quá nhiều, thử lại sau")
				return
			}
		}
		// Everything except ping goes over TLS; plain HTTP only gets an "update the app" answer.
		if r.TLS == nil && r.URL.Path != "/api/ping" {
			errJSON(w, 426, "Cần cập nhật app Stark Link (kết nối mã hoá)")
			return
		}
		if auth {
			got := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
			if subtle.ConstantTimeCompare([]byte(got), []byte(c.Token)) != 1 {
				if !home {
					remoteFailed(r)
				}
				time.Sleep(300 * time.Millisecond)
				errJSON(w, 401, "sai mã truy cập")
				return
			}
		}
		h(w, r, c)
	}
}

func (s *server) handlePing(w http.ResponseWriter, r *http.Request, c *Config) {
	writeJSON(w, 200, map[string]any{"ok": true, "app": "pcremote", "name": c.Name, "version": appVersion})
}

func (s *server) handlePair(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost {
		errJSON(w, 405, "POST")
		return
	}
	var body struct {
		PIN    string `json:"pin"`
		Device string `json:"device"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.PairPIN == "" || time.Now().After(c.PairExpiry) {
		errJSON(w, 410, "Mã ghép nối đã hết hạn. Chạy 'MA GHEP NOI.bat' trên PC để lấy mã mới.")
		return
	}
	if subtle.ConstantTimeCompare([]byte(strings.TrimSpace(body.PIN)), []byte(c.PairPIN)) != 1 {
		s.pairFails++
		time.Sleep(time.Second)
		if s.pairFails >= 5 {
			c.PairPIN = ""
			_ = saveConfig(c)
			s.pairFails = 0
			errJSON(w, 403, "Sai quá 5 lần, mã đã bị huỷ. Lấy mã mới trên PC.")
			return
		}
		errJSON(w, 403, "Sai mã ghép nối")
		return
	}
	s.pairFails = 0
	c.PairPIN = ""
	_ = saveConfig(c)
	st := stats.status(c.Name)
	logf("Đã ghép nối với thiết bị: %s", body.Device)
	writeJSON(w, 200, map[string]any{
		"token": c.Token, "name": c.Name, "mac": st.MAC, "ip": st.IP, "port": c.Port, "version": appVersion,
		"certSha256": certSHA, "ntfyTopic": c.NtfyTopic,
	})
}

func (s *server) handleStatus(w http.ResponseWriter, r *http.Request, c *Config) {
	st := stats.status(c.Name)
	st.PublicIP, st.DDNSOK = homeAddr.snapshot()
	writeJSON(w, 200, st)
}

func (s *server) handleHistory(w http.ResponseWriter, r *http.Request, c *Config) {
	days, _ := strconv.Atoi(r.URL.Query().Get("days"))
	if days <= 0 || days > 60 {
		days = 30
	}
	writeJSON(w, 200, buildHistory(days))
}

func (s *server) handlePower(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost {
		errJSON(w, 405, "POST")
		return
	}
	var body struct {
		Action string `json:"action"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	switch body.Action {
	case "shutdown", "restart", "sleep", "hibernate":
	default:
		errJSON(w, 400, "lệnh không hợp lệ")
		return
	}
	s.mu.Lock()
	if time.Since(s.lastAction) < 5*time.Second {
		s.mu.Unlock()
		errJSON(w, 429, "Vừa gửi lệnh, đợi vài giây")
		return
	}
	s.lastAction = time.Now()
	s.mu.Unlock()

	act("power", "Điện thoại gửi lệnh: %s", map[string]string{"shutdown": "tắt máy", "restart": "khởi động lại", "sleep": "ngủ", "hibernate": "ngủ đông"}[body.Action])
	writeJSON(w, 200, map[string]any{"ok": true, "action": body.Action})
	if f, ok := w.(http.Flusher); ok {
		f.Flush()
	}
	go func() {
		stats.save()
		time.Sleep(1500 * time.Millisecond)
		if err := doPower(body.Action); err != nil {
			logf("Lệnh %s lỗi: %v", body.Action, err)
		}
	}()
}

func (s *server) handleSchedule(w http.ResponseWriter, r *http.Request, c *Config) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, 200, sched.get())
	case http.MethodPost, http.MethodPut:
		var body Schedule
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&body); err != nil {
			errJSON(w, 400, "dữ liệu không hợp lệ")
			return
		}
		if err := sched.set(body); err != nil {
			errJSON(w, 400, err.Error())
			return
		}
		writeJSON(w, 200, map[string]any{"ok": true, "schedule": sched.get(), "status": sched.status()})
	default:
		errJSON(w, 405, "GET/POST")
	}
}

func (s *server) handleSnooze(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost {
		errJSON(w, 405, "POST")
		return
	}
	var body struct {
		Minutes int  `json:"minutes"`
		Skip    bool `json:"skip"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1024)).Decode(&body); err != nil || body.Minutes < 0 || body.Minutes > 24*60 {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	until := sched.snooze(body.Minutes, body.Skip)
	writeJSON(w, 200, map[string]any{"ok": true, "until": until.Unix()})
}

// handleNextSlot: for the Claude task on this PC – is there a planned AutoBro slot right now?
// Loopback only, no token (like /api/report).
func (s *server) handleNextSlot(w http.ResponseWriter, r *http.Request) {
	if !isLoopback(r) {
		errJSON(w, 403, "chỉ dùng trên chính PC")
		return
	}
	e, ok := auto.nextSlot(time.Now())
	out := map[string]any{"slot": ok}
	if ok {
		out["label"], out["at"], out["time"] = e.Label, e.At, time.Unix(e.At, 0).Format("15:04 02/01")
	}
	writeJSON(w, 200, out)
}

// handleActivity: newest-first feed of what happened on the PC.
func (s *server) handleActivity(w http.ResponseWriter, r *http.Request, c *Config) {
	n, _ := strconv.Atoi(r.URL.Query().Get("n"))
	if n <= 0 || n > keepActivities {
		n = 30
	}
	writeJSON(w, 200, map[string]any{"items": recentActivities(n), "reports": auto.reports(10)})
}

// handlePending: answer the "PC will sleep in 2 minutes" warning from the app.
func (s *server) handlePending(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost {
		errJSON(w, 405, "POST")
		return
	}
	var body struct {
		Op      string `json:"op"` // now | cancel | snooze
		Minutes int    `json:"minutes"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 512)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	op := body.Op
	switch op {
	case "now", "cancel":
	case "snooze":
		if body.Minutes <= 0 || body.Minutes > 240 {
			body.Minutes = 15
		}
		op = fmt.Sprintf("snooze:%d", body.Minutes)
	default:
		errJSON(w, 400, "lệnh không hợp lệ")
		return
	}
	if !sched.command(op) {
		errJSON(w, 409, "Không có lệnh nào đang chờ")
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (s *server) handleInfo(w http.ResponseWriter, r *http.Request, c *Config) {
	writeJSON(w, 200, map[string]any{"version": appVersion, "certSha256": certSHA, "ntfyTopic": c.NtfyTopic, "name": c.Name})
}

func isLoopback(r *http.Request) bool {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return false
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

// handleReport: automations (e.g. the Claude task driving Chrome on this PC) report results here.
// From the PC itself (127.0.0.1) no token is needed – that's how a browser tab can report.
func (s *server) handleReport(w http.ResponseWriter, r *http.Request) {
	if !isLoopback(r) {
		s.guard(true, func(w http.ResponseWriter, r *http.Request, c *Config) { s.reportBody(w, r) })(w, r)
		return
	}
	s.reportBody(w, r)
}

func (s *server) reportBody(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	rep := AutoReport{Time: time.Now().Unix(), Task: q.Get("task"), Status: q.Get("status"), Message: q.Get("message")}
	if it := q.Get("items"); it != "" { // JSON array of vouchers, URL-encoded
		_ = json.Unmarshal([]byte(it), &rep.Items)
	}
	if r.Method == http.MethodPost {
		_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 65536)).Decode(&rep)
		rep.Time = time.Now().Unix()
	}
	if len(rep.Items) > 40 {
		rep.Items = rep.Items[:40]
	}
	for i := range rep.Items {
		rep.Items[i].clean()
		if rep.Items[i].Status != "ok" {
			rep.Items[i].Status = "fail"
		}
	}
	if rep.Task == "" {
		rep.Task = "Tác vụ"
	}
	if rep.Status != "ok" && rep.Status != "fail" {
		rep.Status = "info"
	}
	if len(rep.Message) > 1500 {
		rep.Message = rep.Message[:1500]
	}
	auto.addReport(rep)
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	fmt.Fprint(w, "<html><body style='font-family:sans-serif'><h3>Stark Link đã nhận báo cáo ✓</h3></body></html>")
}

func (s *server) handleAutoStatus(w http.ResponseWriter, r *http.Request, c *Config) {
	user := consoleUser()
	writeJSON(w, 200, map[string]any{
		"user":             user,
		"chrome":           user != "" && processRunning("chrome.exe"),
		"claude":           user != "" && processRunning("claude.exe"),
		"noPasswordOnWake": noPasswordOnWake(),
		"events":           auto.upcoming(8),
		"reports":          auto.reports(30),
	})
}

func (s *server) handleAutoLaunch(w http.ResponseWriter, r *http.Request, c *Config) {
	var body struct {
		App string `json:"app"`
	}
	_ = json.NewDecoder(http.MaxBytesReader(w, r.Body, 512)).Decode(&body)
	var path string
	var args []string
	switch body.App {
	case "chrome":
		path = chromePath()
	case "claude":
		path, args = claudeLaunch()
	default:
		errJSON(w, 400, "app không hợp lệ")
		return
	}
	if path == "" {
		errJSON(w, 404, "Không tìm thấy "+body.App+" trên PC")
		return
	}
	if err := runInUserSession(path, args...); err != nil {
		errJSON(w, 409, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true})
}

func (s *server) handleAutoSettings(w http.ResponseWriter, r *http.Request, c *Config) {
	var body struct {
		NoPasswordOnWake *bool `json:"noPasswordOnWake"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 512)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	if body.NoPasswordOnWake != nil {
		if err := setNoPasswordOnWake(*body.NoPasswordOnWake); err != nil {
			errJSON(w, 500, err.Error())
			return
		}
		logf("AutoBro: không hỏi mật khẩu khi thức dậy = %v", *body.NoPasswordOnWake)
	}
	writeJSON(w, 200, map[string]any{"ok": true, "noPasswordOnWake": noPasswordOnWake()})
}

func (s *server) handleAutoPlan(w http.ResponseWriter, r *http.Request, c *Config) {
	var body struct {
		Events []AutoEvent `json:"events"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(&body); err != nil {
		errJSON(w, 400, "dữ liệu không hợp lệ")
		return
	}
	if err := auto.setPlan(body.Events); err != nil {
		errJSON(w, 500, err.Error())
		return
	}
	writeJSON(w, 200, map[string]any{"ok": true, "events": auto.upcoming(8)})
}

var certSHA string

func runServer(c *Config) error {
	s := &server{}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/ping", s.guard(false, s.handlePing))
	mux.HandleFunc("/api/pair", s.guard(false, s.handlePair))
	mux.HandleFunc("/api/status", s.guard(true, s.handleStatus))
	mux.HandleFunc("/api/history", s.guard(true, s.handleHistory))
	mux.HandleFunc("/api/power", s.guard(true, s.handlePower))
	mux.HandleFunc("/api/schedule", s.guard(true, s.handleSchedule))
	mux.HandleFunc("/api/schedule/snooze", s.guard(true, s.handleSnooze))
	mux.HandleFunc("/api/addr", s.guard(true, s.handleAddr))
	mux.HandleFunc("/api/info", s.guard(true, s.handleInfo))
	mux.HandleFunc("/api/autobro/next", s.handleNextSlot)
	mux.HandleFunc("/api/autobro/reports", s.guard(true, func(w http.ResponseWriter, r *http.Request, c *Config) {
		writeJSON(w, 200, map[string]any{"reports": auto.reports(150)})
	}))
	mux.HandleFunc("/api/activity", s.guard(true, s.handleActivity))
	mux.HandleFunc("/api/pending", s.guard(true, s.handlePending))
	mux.HandleFunc("/api/update", s.guard(true, s.handleUpdate))
	mux.HandleFunc("/api/report", s.handleReport)
	mux.HandleFunc("/api/autobro/status", s.guard(true, s.handleAutoStatus))
	mux.HandleFunc("/api/autobro/launch", s.guard(true, s.handleAutoLaunch))
	mux.HandleFunc("/api/autobro/settings", s.guard(true, s.handleAutoSettings))
	mux.HandleFunc("/api/autobro/plan", s.guard(true, s.handleAutoPlan))
	cert, fp, err := loadOrCreateCert()
	if err != nil {
		return fmt.Errorf("chứng chỉ TLS: %w", err)
	}
	certSHA = fp
	srv := &http.Server{
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       120 * time.Second, // agent updates upload a few MB
		WriteTimeout:      120 * time.Second,
	}
	ln, err := net.Listen("tcp", fmt.Sprintf(":%d", c.Port))
	if err != nil {
		return err
	}
	logf("Đang lắng nghe cổng %d (HTTPS, chứng chỉ %s…)", c.Port, fp[:16])
	return srv.Serve(newMuxListener(ln, &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS12}))
}
