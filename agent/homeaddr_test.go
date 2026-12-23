package main

import (
	"strings"
	"testing"
)

func TestAddrSeal(t *testing.T) {
	s, err := sealAddr("tok", addrMsg{IP: "203.0.113.7", T: 5})
	if err != nil || strings.Contains(s, "203.0") {
		t.Fatal(s, err)
	}
	if m, err := openAddr("tok", s); err != nil || m.IP != "203.0.113.7" || m.T != 5 {
		t.Fatal(m, err)
	}
	if _, err := openAddr("other", s); err == nil {
		t.Fatal("another token must not open it")
	}
	if addrTopic("tok") == addrTopic("other") || strings.Contains(addrTopic("tok"), "tok") {
		t.Fatal("topic")
	}
}

func TestAddrParse(t *testing.T) {
	for in, want := range map[string]string{"203.0.113.7\n": "203.0.113.7", "192.168.1.2": "", "100.64.3.4": "", "10.0.0.1": "", "::1": "", "<html>": ""} {
		if got := publicV4(in); got != want {
			t.Fatal(in, got)
		}
	}
	for in, want := range map[string]string{"Home.example.com:51820": "home.example.com", "home.example.com": "home.example.com", "203.0.113.7": "", "203.0.113.7:9": "", "a b": "", "": "", "localhost": ""} {
		if got := ddnsName(in); got != want {
			t.Fatal(in, got)
		}
	}
}

func TestAddrJudge(t *testing.T) {
	var h homeAddress
	steps := []struct {
		ip   string
		got  string
		want bool
	}{{"1.1.1.1", "1.1.1.1", false}, {"2.2.2.2", "1.1.1.1", false}, {"2.2.2.2", "1.1.1.1", true}, {"2.2.2.2", "1.1.1.1", false},
		{"2.2.2.2", "2.2.2.2", false}, {"3.3.3.3", "2.2.2.2", false}, {"3.3.3.3", "2.2.2.2", true}}
	for i, s := range steps {
		if h.judge("n", s.ip, []string{s.got}) != s.want {
			t.Fatal("step", i)
		}
	}
}
