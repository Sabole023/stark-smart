package main

import "testing"

func TestParseACIndex(t *testing.T) {
	both := "Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)\r\n  Subgroup GUID: fea3413e-7e05-4911-9a71-700331f1c294  (Settings belonging to no subgroup)\r\n    Power Setting GUID: 0e796bdb-100d-47d6-a2d5-f7d2daa51f51  (Require a password on wakeup)\r\n      GUID Alias: CONSOLELOCK\r\n      Possible Setting Index: 000\r\n      Possible Setting Friendly Name: No\r\n      Possible Setting Index: 001\r\n      Possible Setting Friendly Name: Yes\r\n    Current AC Power Setting Index: 0x00000000\r\n    Current DC Power Setting Index: 0x00000001\r\n"
	if v, ok := parseACIndex(both); !ok || v != 0 {
		t.Fatalf("both: %v %v", v, ok)
	}
	if v, ok := parseACIndex("  Chỉ mục cài đặt nguồn AC hiện tại: 0x00000001"); !ok || v != 1 {
		t.Fatalf("ac only: %v %v", v, ok)
	}
	if _, ok := parseACIndex("Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e  (Balanced)\r\n  Subgroup GUID: fea3413e-7e05-4911-9a71-700331f1c294"); ok {
		t.Fatal("hidden setting should not parse")
	}
}
