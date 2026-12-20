package main

import (
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"testing"
)

func TestMuxListenerServesTLSAndPlain(t *testing.T) {
	dir := t.TempDir()
	os.Setenv("ProgramData", dir)
	cert, fp, err := loadOrCreateCert()
	if err != nil || len(fp) != 64 {
		t.Fatalf("cert: %v %q", err, fp)
	}
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.TLS != nil {
			io.WriteString(w, "tls")
		} else {
			io.WriteString(w, "plain")
		}
	})
	go http.Serve(newMuxListener(ln, &tls.Config{Certificates: []tls.Certificate{cert}}), mux)
	addr := ln.Addr().String()
	get := func(c *http.Client, url string) string {
		r, err := c.Get(url)
		if err != nil {
			t.Fatal(err)
		}
		defer r.Body.Close()
		b, _ := io.ReadAll(r.Body)
		return string(b)
	}
	if s := get(http.DefaultClient, "http://"+addr+"/"); s != "plain" {
		t.Fatalf("plain got %q", s)
	}
	ins := &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{InsecureSkipVerify: true}}}
	if s := get(ins, "https://"+addr+"/"); !strings.Contains(s, "tls") {
		t.Fatalf("tls got %q", s)
	}
}
