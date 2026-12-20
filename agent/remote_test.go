package main

import (
	"net/http/httptest"
	"testing"
)

func TestRemoteBlockAfterTenFailures(t *testing.T) {
	r := httptest.NewRequest("GET", "/api/status", nil)
	r.RemoteAddr = "203.0.113.9:5555"
	for i := 0; i < 9; i++ {
		remoteFailed(r)
	}
	if remoteBlocked(r) {
		t.Fatal("blocked too early")
	}
	remoteFailed(r)
	if !remoteBlocked(r) {
		t.Fatal("should be blocked after 10 failures")
	}
	other := httptest.NewRequest("GET", "/api/status", nil)
	other.RemoteAddr = "198.51.100.4:1234"
	if remoteBlocked(other) {
		t.Fatal("other address must not be blocked")
	}
}

func TestFirewallRemote(t *testing.T) {
	c := &Config{AllowedNets: []string{"192.168.0.0/16", "10.0.0.0/8"}}
	if firewallRemote(c) != "192.168.0.0/16,10.0.0.0/8" {
		t.Fatal(firewallRemote(c))
	}
	c.AllowInternet = true
	if firewallRemote(c) != "any" {
		t.Fatal("want any")
	}
}
