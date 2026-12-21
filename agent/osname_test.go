package main

import "testing"

func TestWindowsName(t *testing.T) {
	out := "\r\nHKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\r\n    ProductName    REG_SZ    Windows 10 Pro\r\n\r\n"
	if got := regValue(out, "ProductName"); got != "Windows 10 Pro" {
		t.Fatalf("regValue = %q", got)
	}
	if got := windowsName("Windows 10 Pro", "26100", "24H2"); got != "Windows 11 Pro 24H2" {
		t.Fatalf("windowsName = %q", got)
	}
	if got := windowsName("Windows 10 Home", "19045", "22H2"); got != "Windows 10 Home 22H2" {
		t.Fatalf("windowsName = %q", got)
	}
}
