package simcache

import (
	"fmt"
	"io"
	"os"
	"path/filepath"
	"scia.tools/internal/simdevices"
	"testing"
)

func exists(t *testing.T, path string) bool {
	t.Helper()
	_, err := os.Stat(path)
	return err == nil
}

type fakeSimulators struct {
	dataPath, state, afterShutdown string
	shutdowns                      int
}

func (f *fakeSimulators) Lookup(string) (simdevices.Device, error) {
	return simdevices.Device{State: f.state, DataPath: f.dataPath}, nil
}
func (f *fakeSimulators) Shutdown(string) error {
	f.shutdowns++
	f.state = f.afterShutdown
	return nil
}
func writeSized(t *testing.T, path string, size int64) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	// diskUsageは実際に使うブロックで数えるので、穴のあるファイルにせず中身を書く。
	if _, err := f.Write(make([]byte, size)); err != nil {
		t.Fatal(err)
	}
}

const testLimit = 1 << 20

func TestCleanRemovesCachesOnlyOverLimitAndWhenShutdown(t *testing.T) {
	for _, c := range []struct {
		name                 string
		size                 int64
		state, afterShutdown string
		removed, fails       bool
		shutdowns            int
	}{
		{name: "上限未満なら起動中でも触らない", size: testLimit / 2, state: "Booted", afterShutdown: "Shutdown"},
		{name: "上限を超えて起動中なら終了してから消す", size: testLimit, state: "Booted", afterShutdown: "Shutdown", removed: true, shutdowns: 1},
		{name: "上限を超えて終了済みならそのまま消す", size: testLimit, state: "Shutdown", removed: true},
		{name: "終了できなければ消さずに失敗する", size: testLimit, state: "Booted", afterShutdown: "Booted", fails: true, shutdowns: 1},
	} {
		t.Run(c.name, func(t *testing.T) {
			data := t.TempDir()
			for i, rel := range Paths[:2] {
				writeSized(t, filepath.Join(data, rel, "cache", fmt.Sprint(i)), c.size/2)
			}
			for _, rel := range Paths[2:] {
				writeSized(t, filepath.Join(data, rel, "entry"), 1)
			}
			keychain := filepath.Join(data, "Library/Keychains/keychain-2-debug.db")
			writeSized(t, keychain, 1)
			sims := &fakeSimulators{dataPath: data, state: c.state, afterShutdown: c.afterShutdown}
			err := Clean(io.Discard, sims, "Scia Remote 1", testLimit)
			if (err != nil) != c.fails {
				t.Fatalf("error: %v", err)
			}
			if sims.shutdowns != c.shutdowns {
				t.Errorf("shutdowns: %d != %d", sims.shutdowns, c.shutdowns)
			}
			for _, rel := range Paths {
				entries, err := os.ReadDir(filepath.Join(data, rel))
				if err != nil {
					t.Fatalf("%s: %v", rel, err)
				}
				if (len(entries) == 0) != c.removed {
					t.Errorf("%s: %d entries left", rel, len(entries))
				}
			}
			if !exists(t, keychain) {
				t.Error("removed outside the caches")
			}
		})
	}
}
