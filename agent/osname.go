package main

import (
	"runtime"
	"strconv"
	"strings"
	"sync"
)

var (
	osOnce sync.Once
	osText string
)

// osName returns e.g. "Windows 11 Pro 24H2" (read once from the registry).
func osName() string {
	osOnce.Do(func() {
		if runtime.GOOS != "windows" {
			return
		}
		const key = `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion`
		get := func(v string) string {
			out, err := run("reg", "query", key, "/v", v)
			if err != nil {
				return ""
			}
			return regValue(out, v)
		}
		osText = windowsName(get("ProductName"), get("CurrentBuildNumber"), get("DisplayVersion"))
	})
	return osText
}

// regValue pulls the data column out of `reg query` output for one value.
func regValue(out, name string) string {
	for _, line := range strings.Split(out, "\n") {
		f := strings.Fields(strings.TrimSpace(line))
		if len(f) >= 3 && strings.EqualFold(f[0], name) && strings.HasPrefix(f[1], "REG_") {
			return strings.Join(f[2:], " ")
		}
	}
	return ""
}

// windowsName fixes the registry's "Windows 10" on Windows 11 (build 22000+) and adds the release (24H2…).
func windowsName(product, build, display string) string {
	if product == "" {
		return ""
	}
	if b, err := strconv.Atoi(strings.TrimSpace(build)); err == nil && b >= 22000 {
		product = strings.Replace(product, "Windows 10", "Windows 11", 1)
	}
	if display != "" {
		product += " " + display
	}
	return product
}
