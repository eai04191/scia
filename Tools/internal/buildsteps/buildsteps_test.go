package buildsteps

import (
	"encoding/json"
	"os"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"testing"
	"time"
)

func write(t *testing.T, path, contents string, date time.Time) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(contents), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(filepath.Dir(path), date, date); err != nil {
		t.Fatal(err)
	}
}

// 走らせている間に、あとに頼んだビルドや検証のアプリが届くことがある。
func TestCheckedAppIsTheOneThatWasTested(t *testing.T) {
	t.Chdir(t.TempDir())
	requested := time.Now().Add(-time.Minute)
	data, err := json.Marshal(remotejob.Route{Contents: &remotejob.Contents{Requested: requested, Tree: "tested"}})
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv(remotejob.RouteVariable, string(data))
	const app, checked = "DerivedData/Build/Products/Debug-iphonesimulator/Scia.app/source", "DerivedData/checked"
	expect := func(wanted string) {
		t.Helper()
		if err := KeepCheckedApp([]string{"tested", "DerivedData"}); err != nil {
			t.Fatal(err)
		}
		if got, _ := os.ReadFile(checked + "/Scia.app/source"); string(got) != wanted {
			t.Fatalf("app: %q, want %q", got, wanted)
		}
	}
	write(t, app, "of a later build", requested.Add(time.Second))
	expect("")
	write(t, app, "tested", requested)
	expect("tested")
	// あとに頼んだ検証の結果が届いたら、置き換えられる。
	if info, err := os.Stat(checked); err != nil || !info.ModTime().Equal(requested) {
		t.Fatalf("date: %v %v, want %v", info.ModTime(), err, requested)
	}
	if err := os.RemoveAll(checked); err != nil {
		t.Fatal(err)
	}
	write(t, checked+"/Scia.app/source", "of a later check", time.Now())
	write(t, checked+"/tree", "later", requested.Add(time.Second))
	expect("of a later check")
}
