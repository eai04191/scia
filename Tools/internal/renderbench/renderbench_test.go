package renderbench

import (
	"fmt"
	"strings"
	"testing"
)

func TestSummary(t *testing.T) {
	text := ""
	for i, v := range []int{10, 11, 12, 13, 14, 15, 16, 17, 1000} {
		text += fmt.Sprintf("RENDER_BENCH layout=false sample=%d rows=500 ms=%d\nRENDER_BENCH layout=true sample=%d rows=500 ms=100\n", i, v, i)
	}
	text += "✔ Test measureRows(layout:) with 2 test cases passed after 0.1 seconds.\n** TEST SUCCEEDED **\n"
	for _, marker := range []string{"** TEST SUCCEEDED **", "** TEST EXECUTE SUCCEEDED **"} {
		s, err := Summarize(strings.ReplaceAll(text, "** TEST SUCCEEDED **", marker))
		if err != nil || s["configuration"].Median != 14 || s["configuration"].Range != [2]float64{10, 1000} || s["configuration_and_layout"].Median != 100 {
			t.Fatalf("%v %v", s, err)
		}
	}
	for _, marker := range []string{"** TEST FAILED **", "** TEST INTERRUPTED **", "** TEST EXECUTE FAILED **", "** TEST EXECUTE INTERRUPTED **", ""} {
		if _, err := Summarize(strings.ReplaceAll(text, "** TEST SUCCEEDED **", marker)); err == nil {
			t.Fatal(marker)
		}
	}
	first := strings.Split(text, "\n")[0]
	for _, bad := range []string{text + first, strings.ReplaceAll(text, first, ""), text + strings.ReplaceAll(first, "sample=0", "sample=9"), strings.ReplaceAll(text, "rows=500", "rows=100"), strings.ReplaceAll(text, "Test measureRows(layout:)", "another test")} {
		if _, err := Summarize(bad); err == nil {
			t.Fatal(bad)
		}
	}
}
