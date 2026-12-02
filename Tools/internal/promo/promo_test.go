package promo

import (
	"testing"
)

func TestMarkersUseVideoTimestamps(t *testing.T) {
	log := `frame:0 pts:0 pts_time:0
lavfi.signalstats.UAVG=190
lavfi.signalstats.VAVG=210
frame:1 pts:1 pts_time:0.032
lavfi.signalstats.UAVG=150
lavfi.signalstats.VAVG=150
frame:2 pts:2 pts_time:3.125
lavfi.signalstats.UAVG=190
lavfi.signalstats.VAVG=210
`
	start, end, ok := markers(log)
	if !ok || start != 0.032 || end != 3.125 {
		t.Fatalf("%v %v %v", start, end, ok)
	}
	for _, bad := range []string{"", log[:len(log)/2]} {
		if _, _, ok := markers(bad); ok {
			t.Fatal("accepted incomplete markers")
		}
	}
}
