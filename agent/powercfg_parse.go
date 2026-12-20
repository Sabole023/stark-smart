package main

import (
	"regexp"
	"strconv"
	"strings"
)

var hexIndex = regexp.MustCompile(`:\s*0x([0-9a-fA-F]+)\s*$`)

// parseACIndex pulls the AC value out of "powercfg /q(h) <scheme> <sub> <setting>" output.
// Windows prints the AC line and then the DC line (any UI language), each ending in ": 0x…".
// Desktops sometimes print only the AC line.
func parseACIndex(out string) (int64, bool) {
	var vals []int64
	for _, line := range strings.Split(out, "\n") {
		if m := hexIndex.FindStringSubmatch(strings.TrimSpace(line)); m != nil {
			v, err := strconv.ParseInt(m[1], 16, 64)
			if err == nil {
				vals = append(vals, v)
			}
		}
	}
	switch len(vals) {
	case 0:
		return 0, false
	case 1:
		return vals[0], true
	default:
		return vals[len(vals)-2], true
	}
}
