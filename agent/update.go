package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// handleUpdate receives a new pcagent.exe from the phone (which downloaded it from the private
// GitHub release with its read-only token), checks it, swaps it in and restarts the agent.
func (s *server) handleUpdate(w http.ResponseWriter, r *http.Request, c *Config) {
	if r.Method != http.MethodPost || r.TLS == nil {
		errJSON(w, 405, "POST qua HTTPS")
		return
	}
	want := strings.ToLower(strings.TrimSpace(r.Header.Get("X-Sha256")))
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 40<<20))
	if err != nil {
		errJSON(w, 400, "file quá lớn hoặc lỗi tải lên")
		return
	}
	sum := sha256.Sum256(body)
	if want == "" || hex.EncodeToString(sum[:]) != want {
		errJSON(w, 400, "mã kiểm tra SHA-256 không khớp")
		return
	}
	if len(body) < 1<<20 || !bytes.HasPrefix(body, []byte("MZ")) {
		errJSON(w, 400, "không phải file chương trình Windows")
		return
	}
	self, err := os.Executable()
	if err != nil {
		errJSON(w, 500, err.Error())
		return
	}
	dir := filepath.Dir(self)
	newPath := filepath.Join(dir, "pcagent.new.exe")
	oldPath := filepath.Join(dir, "pcagent.old.exe")
	if err := os.WriteFile(newPath, body, 0o755); err != nil {
		errJSON(w, 500, "không ghi được file: "+err.Error())
		return
	}
	_ = os.Remove(oldPath)
	if err := os.Rename(self, oldPath); err != nil { // a running .exe can be renamed, not overwritten
		errJSON(w, 500, "không thay được file: "+err.Error())
		return
	}
	if err := os.Rename(newPath, self); err != nil {
		_ = os.Rename(oldPath, self)
		errJSON(w, 500, "không thay được file: "+err.Error())
		return
	}
	act("system", "Cập nhật chương trình Stark Link trên PC (%d KB)", len(body)/1024)
	writeJSON(w, 200, map[string]any{"ok": true})
	if f, ok := w.(http.Flusher); ok {
		f.Flush()
	}
	go func() {
		stats.save()
		time.Sleep(time.Second)
		if err := detachedRestart(); err != nil {
			logf("Không tự khởi động lại được: %v", err)
		}
		os.Exit(0)
	}()
}

func cleanupOldExe() {
	if self, err := os.Executable(); err == nil {
		_ = os.Remove(filepath.Join(filepath.Dir(self), "pcagent.old.exe"))
	}
}
