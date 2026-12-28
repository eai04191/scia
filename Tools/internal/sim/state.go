package sim

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/simdevices"
	"scia.tools/internal/tool"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"
)

const bundleID = "net.mizle.scia"

var numberedRE = regexp.MustCompile(`^Scia [0-9]+$`)
var poolRE = regexp.MustCompile(`^Scia ([0-9]+|iPad [0-9]+|Duo)$`)
var uuidRE = regexp.MustCompile(`^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$`)

type device = simdevices.Device
type runner struct {
	ctx          context.Context
	now          func() time.Time
	leaseSeconds int64
}

func fail(format string, args ...any) error { return fmt.Errorf("sim: "+format, args...) }
func (r runner) run(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.WaitContext(r.ctx, cmd)
}
func output(name string, args ...string) (string, error) {
	b, err := tool.Output(name, args...)
	return strings.TrimSpace(string(b)), err
}
func quiet(name string, args ...string) (string, error) {
	b, err := exec.Command(name, args...).Output()
	return strings.TrimSpace(string(b)), err
}
func (r runner) sleep(d time.Duration) error {
	timer := time.NewTimer(d)
	defer timer.Stop()
	select {
	case <-r.ctx.Done():
		return r.ctx.Err()
	case <-timer.C:
		return nil
	}
}
func devices() ([]device, error) {
	data, err := tool.Output("xcrun", "simctl", "list", "devices", "-j")
	if err != nil {
		return nil, err
	}
	return simdevices.Read(data)
}
func findDevice(name string) (device, error) {
	ds, err := devices()
	if err != nil {
		return device{}, err
	}
	for _, d := range ds {
		if d.Name == name || d.UDID == name {
			return d, nil
		}
	}
	return device{}, fail("端末が見つからない: %s", name)
}

// Destination は名前で選んだシミュレーターを、xcodebuildの-destinationに渡す形で返す。
// 名前では渡さない。OSを書かずに名前で渡すと、xcodebuildは使っているXcodeが対応する最新のiOSの端末しか探さず、それより古いiOSの端末は見つからない。
// 同じ名前の端末が複数あれば、iOSがいちばん新しいものにする。標準の端末（iPhone Airなど）は入れたiOSのランタイムごとに同じ名前で作られるため。
func Destination(name string) (string, error) {
	ds, err := devices()
	if err != nil {
		return "", err
	}
	var newest device
	for _, d := range ds {
		if d.Name == name && (d.IsAvailable == nil || *d.IsAvailable) && naturalLess(newest.Runtime, d.Runtime) {
			newest = d
		}
	}
	if newest.UDID == "" {
		return "", fail("使えるシミュレーターが見つからない: %s", name)
	}
	return "platform=iOS Simulator,id=" + newest.UDID, nil
}
func naturalLess(a, b string) bool {
	ar, br := []rune(a), []rune(b)
	for len(ar) > 0 && len(br) > 0 {
		if ar[0] >= '0' && ar[0] <= '9' && br[0] >= '0' && br[0] <= '9' {
			i, j := 0, 0
			for i < len(ar) && ar[i] >= '0' && ar[i] <= '9' {
				i++
			}
			for j < len(br) && br[j] >= '0' && br[j] <= '9' {
				j++
			}
			x, _ := strconv.Atoi(string(ar[:i]))
			y, _ := strconv.Atoi(string(br[:j]))
			if x != y {
				return x < y
			}
			ar, br = ar[i:], br[j:]
			continue
		}
		if ar[0] != br[0] {
			return ar[0] < br[0]
		}
		ar, br = ar[1:], br[1:]
	}
	return len(ar) < len(br)
}
func pool(numbered bool) ([]string, error) {
	ds, err := devices()
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	var result []string
	for _, d := range ds {
		if !seen[d.Name] && poolRE.MatchString(d.Name) && (!numbered || numberedRE.MatchString(d.Name)) {
			seen[d.Name] = true
			result = append(result, d.Name)
		}
	}
	sort.Slice(result, func(i, j int) bool {
		a, b := numberedRE.MatchString(result[i]), numberedRE.MatchString(result[j])
		if a != b {
			return a
		}
		return naturalLess(result[i], result[j])
	})
	return result, nil
}
func lockRoot() (string, error) {
	common, err := output("git", "rev-parse", "--path-format=absolute", "--git-common-dir")
	if err != nil {
		return "", fail("gitのリポジトリの外で走らせている")
	}
	dir := filepath.Join(common, "sim-locks")
	return dir, os.MkdirAll(dir, 0755)
}
func borrower() (string, error) {
	s, err := output("git", "rev-parse", "--show-toplevel")
	if err != nil {
		return "", fail("gitのworktreeの外で走らせている")
	}
	return s, nil
}
func (r runner) holder(sim string) (string, error) {
	root, err := lockRoot()
	if err != nil {
		return "", err
	}
	data, err := os.ReadFile(filepath.Join(root, sim+".lease"))
	if os.IsNotExist(err) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	since, holder, ok := strings.Cut(strings.TrimSpace(string(data)), " ")
	if !ok {
		return "", fail("貸し出しの記録を読めない: %s", sim)
	}
	n, err := strconv.ParseInt(since, 10, 64)
	if err != nil {
		return "", err
	}
	if r.now().Unix()-n > r.leaseSeconds {
		return "", nil
	}
	return holder, nil
}
func buildState(sim string) (string, error) {
	root, err := lockRoot()
	if err != nil {
		return "", err
	}
	data, err := os.ReadFile(filepath.Join(root, sim+".build"))
	if os.IsNotExist(err) {
		return "", nil
	}
	return strings.TrimSpace(string(data)), err
}
func (r runner) requireLease(sim string) error {
	holder, err := r.holder(sim)
	if err != nil {
		return err
	}
	me, err := borrower()
	if err != nil {
		return err
	}
	if holder != me {
		if holder == "" {
			holder = "なし"
		}
		return fail("%sを借りていない（借りているもの: %s）。先にTools/run sim acquireで借りる", sim, holder)
	}
	tests, err := runningTests(sim)
	if err != nil {
		return fail("%sでテストが走っているかを調べられない", sim)
	}
	if tests != "" {
		return fail("%sではmake testが走っている。終わるまで触らない\n%s", sim, tests)
	}
	return nil
}
func (r runner) withGuard(fn func() error) error {
	root, err := lockRoot()
	if err != nil {
		return err
	}
	lock, err := tool.Lock(r.ctx, filepath.Join(root, ".guard"), 30*time.Second)
	if err != nil {
		return err
	}
	defer lock.Close()
	return fn()
}
func (r runner) releaseOne(me, sim string) error {
	holder, err := r.holder(sim)
	if err != nil {
		return err
	}
	if holder != me {
		return nil
	}
	root, err := lockRoot()
	if err != nil {
		return err
	}
	err = os.Remove(filepath.Join(root, sim+".lease"))
	if os.IsNotExist(err) {
		return nil
	}
	return err
}
func (r runner) release(me string, numbered bool) error {
	sims, err := pool(numbered)
	if err != nil {
		return err
	}
	for _, sim := range sims {
		if err = r.releaseOne(me, sim); err != nil {
			return err
		}
	}
	return nil
}
func (r runner) ready(me, sim string) error {
	holder, err := r.holder(sim)
	if err != nil {
		return err
	}
	if holder != me {
		return fail("%sを借りていない（借りているもの: %s）", sim, holder)
	}
	root, err := lockRoot()
	if err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(root, sim+".build"), []byte(me+" ready\n"), 0644)
}
func (r runner) acquireTry(me, want string) (string, error) {
	root, err := lockRoot()
	if err != nil {
		return "", err
	}
	sims, err := pool(want == "")
	if err != nil {
		return "", err
	}
	held := ""
	for _, sim := range sims {
		holder, err := r.holder(sim)
		if err != nil {
			return "", err
		}
		if holder != me {
			continue
		}
		if want == "" || want == sim {
			held = sim
		} else if err = r.releaseOne(me, sim); err != nil {
			return "", err
		}
	}
	claim := func(sim string) (string, error) {
		if err := os.WriteFile(filepath.Join(root, sim+".lease"), []byte(fmt.Sprintf("%d %s\n", r.now().Unix(), me)), 0644); err != nil {
			return "", err
		}
		state, err := buildState(sim)
		if err != nil {
			return "", err
		}
		if state == me+" ready" {
			return sim + " ready", nil
		}
		if sim != held {
			if err := os.WriteFile(filepath.Join(root, sim+".build"), []byte(me+" claimed\n"), 0644); err != nil {
				return "", err
			}
		}
		return sim + " claimed", nil
	}
	if held != "" {
		tests, err := runningTests(held)
		if err != nil {
			return "", fail("%sでテストが走っているかを調べられない", held)
		}
		if tests != "" {
			return "", fail("%sではmake testが走っている。終わるまで触らない（Tools/run sim busy '%s'で確かめる）\n%s", held, held, tests)
		}
		return claim(held)
	}
	if want != "" {
		sims = []string{want}
	}
	var preferred, others []string
	for _, sim := range sims {
		state, err := buildState(sim)
		if err != nil {
			return "", err
		}
		if state == me+" ready" {
			preferred = append(preferred, sim)
		} else {
			others = append(others, sim)
		}
	}
	for _, sim := range append(preferred, others...) {
		holder, err := r.holder(sim)
		if err != nil {
			return "", err
		}
		if holder != "" {
			continue
		}
		busy, err := busyProcs(sim, me)
		if err != nil {
			return "", fail("%sを使っている処理を調べられない", sim)
		}
		if busy != "" {
			continue
		}
		tests, err := runningTests(sim)
		if err != nil {
			return "", fail("%sでテストが走っているかを調べられない", sim)
		}
		if tests != "" {
			continue
		}
		return claim(sim)
	}
	return "", tool.ExitCode(75)
}

// Held は、このworktreeが借りている端末のうち、端末を指定しないmake testが使うものの名前を返す。借りていなければ空を返す。
func Held(ctx context.Context) (string, error) {
	leaseSeconds, err := envSeconds("LEASE_SECONDS", 1800)
	if err != nil {
		return "", err
	}
	sims, err := pool(false)
	if err != nil {
		return "", err
	}
	return runner{ctx, time.Now, leaseSeconds}.heldOf(sims)
}

// Numbered は、名前を指定せずに借りられる、番号の付いた端末かを返す。
func Numbered(sim string) bool { return numberedRE.MatchString(sim) }

// heldOf は、simsのうち、このworktreeが借りている最初の端末を返す。
func (r runner) heldOf(sims []string) (string, error) {
	me, err := borrower()
	if err != nil {
		return "", err
	}
	for _, sim := range sims {
		holder, err := r.holder(sim)
		if err != nil {
			return "", err
		}
		if holder == me {
			return sim, nil
		}
	}
	return "", nil
}
func (r runner) leased(sim string) (string, error) {
	numbered := sim == "--numbered"
	if numbered {
		sim = ""
	}
	sims, err := pool(numbered)
	if err != nil {
		return "", fail("端末のリストを読めない")
	}
	if sim == "" {
		if sim, err = r.heldOf(sims); err != nil {
			return "", err
		}
		if sim == "" {
			return "", fail("端末を借りていない。先にTools/run sim acquireで借りる")
		}
		if err = r.requireLease(sim); err != nil {
			return "", err
		}
	} else if slices.Contains(sims, sim) {
		if err = r.requireLease(sim); err != nil {
			return "", err
		}
	}
	return sim, nil
}
func (r runner) status(out io.Writer) error {
	sims, err := pool(false)
	if err != nil {
		return err
	}
	for _, sim := range sims {
		holder, err := r.holder(sim)
		if err != nil {
			return err
		}
		build, err := buildState(sim)
		if err != nil {
			return err
		}
		procs, err := busyProcs(sim, "")
		if err != nil {
			return err
		}
		count := 0
		if procs != "" {
			count = len(strings.Split(procs, "\n"))
		}
		if holder == "" {
			holder = "なし"
		}
		if build == "" {
			build = "なし"
		}
		fmt.Fprintf(out, "%s: 借り手=%s ビルド=%s 使っている処理=%d件\n", sim, holder, build, count)
	}
	return nil
}
