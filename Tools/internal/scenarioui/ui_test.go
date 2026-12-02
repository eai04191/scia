package scenarioui

import "testing"

func TestTree(t *testing.T) {
	data := []byte(`[{"AXLabel":"root","children":[{"AXValue":"検索","type":"TextField"},{"AXLabel":"投稿 1分前"}]}]`)
	for _, c := range []struct {
		args []string
		out  string
		code int
	}{{[]string{"has", "検索", "TextField"}, "", 0}, {[]string{"has", "検索", "Button"}, "", 1}, {[]string{"contains", "1分前"}, "", 0}, {[]string{"label"}, "root\n", 0}, {[]string{"has", "missing"}, "", 1}} {
		out, code := Query(data, c.args)
		if out != c.out || code != c.code {
			t.Fatalf("%v: %q %d", c.args, out, code)
		}
	}
	if _, code := Query([]byte("invalid"), []string{"label"}); code != 1 {
		t.Fatal(code)
	}
}
