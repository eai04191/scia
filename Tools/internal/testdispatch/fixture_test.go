package testdispatch

import (
	"bytes"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/commandtest"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"testing"
	"time"
)

var entryBinary, workerBinary, shimBinary string

func TestMain(m *testing.M) {
	if len(os.Args) > 1 && os.Args[1] == "fixture-ssh" {
		sshFixture()
	}
	if len(os.Args) > 1 && os.Args[1] == "fixture-tree" {
		tree, err := checkstamp.Tree()
		if err != nil {
			panic(err)
		}
		fmt.Println(tree)
		os.Exit(0)
	}
	// 差し替えるコマンドのフォルダーがPATHに残っていると、起動した入口が、その共有の.gitの順番待ちに並ぶ。
	if _, err := agentshim.LeaveShell(); err != nil {
		panic(err)
	}
	dir, err := os.MkdirTemp("", "scia-dispatch-tests-")
	if err != nil {
		panic(err)
	}
	// 待っているチケットが生きているかは、プロセスのコマンドにtest-dispatchを含むかで見る。
	entryBinary, workerBinary, shimBinary = filepath.Join(dir, "test-dispatch"), filepath.Join(dir, "remote-test-worker"), filepath.Join(dir, "agent-shim")
	for _, path := range []string{entryBinary, workerBinary, shimBinary} {
		cmd := exec.Command("go", "build", "-o", path, "../../cmd/"+filepath.Base(path))
		cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
		if err := cmd.Run(); err != nil {
			os.RemoveAll(dir)
			panic(err)
		}
	}
	code := m.Run()
	os.RemoveAll(dir)
	os.Exit(code)
}

// sshFixture は、sshの代わりに、渡されたスクリプトを別のホームで走らせる。本物と同じく、このプロセスが落ちても、起動したものは走り続ける。
func sshFixture() {
	fixture := os.Getenv("FIXTURE")
	offline := func() bool { _, err := os.Stat(filepath.Join(fixture, "offline")); return err == nil }
	disconnect := func(message string) {
		fmt.Fprintln(os.Stderr, message)
		os.Exit(255)
	}
	if offline() {
		disconnect("ssh: connect to host runner port 22: Operation timed out")
	}
	cmd := exec.Command("/bin/sh", "-c", os.Args[len(os.Args)-1])
	// 手元の環境変数は、sshの先には届かない。
	cmd.Env = []string{"HOME=" + filepath.Join(fixture, "home"), "PATH=" + os.Getenv("PATH"), "FIXTURE=" + fixture, "TMPDIR=" + os.TempDir(), "LANG=" + os.Getenv("LANG")}
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	stdin, _ := cmd.StdinPipe()
	stdout, _ := cmd.StdoutPipe()
	stderr, _ := cmd.StderrPipe()
	if err := cmd.Start(); err != nil {
		panic(err)
	}
	go func() {
		// workerへの依頼を、cutに書いたバイト数だけ送ったところで、1回だけ接続を切る。
		cut := filepath.Join(fixture, "cut")
		if data, err := os.ReadFile(cut); err == nil && strings.HasSuffix(os.Args[len(os.Args)-1], " job") {
			size, _ := strconv.ParseInt(string(data), 10, 64)
			if _, err := io.CopyN(stdin, os.Stdin, size); err == nil {
				_ = os.Remove(cut)
				disconnect("client_loop: send disconnect: Broken pipe")
			}
		}
		_, _ = io.Copy(stdin, os.Stdin)
		stdin.Close()
	}()
	go func() {
		for ; ; time.Sleep(5 * time.Millisecond) {
			if offline() {
				disconnect("client_loop: send disconnect: Broken pipe")
			}
			// 接続は切れないまま、手元からの合図だけが途切れる。
			if os.Remove(filepath.Join(fixture, "lost")) == nil {
				stdin.Close()
			}
		}
	}()
	copied := make(chan struct{}, 2)
	for reader, writer := range map[io.Reader]io.Writer{stdout: os.Stdout, stderr: os.Stderr} {
		go func() {
			_, _ = io.Copy(writer, reader)
			copied <- struct{}{}
		}()
	}
	<-copied
	<-copied
	os.Exit(tool.Code(cmd.Wait()))
}

func script(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0755); err != nil {
		t.Fatal(err)
	}
}

// fixture は、手元のリポジトリと、別のMacの代わりのホーム。sshとビルドのコマンドのほかは、本物の入口とworkerを使う。
type fixture struct {
	t *testing.T
	// 手元のworktree
	root string
	// offlineを置くと、sshがつながらなくなる
	dir string
	// 入口に渡す環境変数
	env []string
}

const fixtureConfig = "SCIA_REMOTE_HOST=runner\nSCIA_REMOTE_KEY=key\nSCIA_REMOTE_SIMS=('Scia Remote 1' 'Scia Remote 2')\n"

func newFixture(t *testing.T) fixture {
	t.Helper()
	t.Parallel()
	commandtest.OpenSources(t)
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	f := fixture{t: t, root: filepath.Join(dir, "root"), dir: dir}
	bin := filepath.Join(dir, "bin")
	test, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	script(t, filepath.Join(bin, "ssh"), `exec "`+test+`" fixture-ssh "$@"`)
	script(t, filepath.Join(bin, "go"), `while [ "$1" != -o ]; do shift; done
mkdir -p "$(dirname "$2")" && cp "$FIXTURE_BINARIES/$(basename "$3")" "$2"`)
	// アプリの代わりは、どの中身からビルドしたかが分かるもの。
	script(t, filepath.Join(bin, "make"), `[ "$1" != --dry-run ] || exit 0
echo "$PWD $*" >> "$FIXTURE/make-run"
products=DerivedData/Build/Products/Debug-iphonesimulator
for goal in "$@"; do case "$goal" in build | warnings | strings) mkdir -p $products/Scia.app && cp project.yml $products/Scia.app/Info.plist ;; esac; done
[ ! -e "$FIXTURE/make" ] || . "$FIXTURE/make"`)
	script(t, filepath.Join(bin, "caffeinate"), `shift; exec "$@"`)
	script(t, filepath.Join(bin, "pmset"), `cat "$FIXTURE/power" 2>/dev/null || echo "Now drawing from 'AC Power'"`)
	script(t, filepath.Join(bin, "xcodebuild"), `[ "$1" != -version ] || { echo "Build version FIXTURE"; exit; }
echo "$PWD $*" >> "$FIXTURE/xcodebuild-run"
[ ! -e "$FIXTURE/xcodebuild" ] || . "$FIXTURE/xcodebuild"`)
	f.set("xcrun", `case "$2" in
list) echo '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-3":[{"name":"Scia Remote 1","state":"Booted"},{"name":"Scia Remote 2","state":"Booted"},{"name":"Scia 1","udid":"PHONE"},{"name":"Scia iPad 1","udid":"PAD"}]}}' ;;
get_app_container) echo "$FIXTURE/container" ;;
esac`)
	for _, name := range []string{"security", "xcrun", "swift"} {
		script(t, filepath.Join(bin, name), `echo "$*" >> "$FIXTURE/`+name+`-run"
[ ! -e "$FIXTURE/`+name+`" ] || . "$FIXTURE/`+name+`"`)
	}
	f.write("project.yml", "name: Scia\n")
	f.write("Packages/SciaCore/Package.swift", "// fixture\n")
	f.write("Packages/SciaCore/Sources/a.txt", "a\n")
	f.write(".gitignore", "DerivedData/\n.build/\n*.xcodeproj\nConfig/Local.xcconfig\nConfig/CacheLocal.xcconfig\n")
	f.write("Scia.xcodeproj/project.pbxproj", "")
	f.write("Config/Base.xcconfig", "\n")
	if err := os.MkdirAll(filepath.Join(dir, "home"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		// 端末の見張りは、依頼が終わっても動き続ける。
		_ = exec.Command("pkill", "-f", regexp.QuoteMeta(f.remote("idle-watch-"))).Run()
		// 別のMacは、結果を返したあとも片付けを続けるので、終わる前に消すと、消したフォルダーにまた書く。
		for deadline := time.Now().Add(30 * time.Second); ; time.Sleep(10 * time.Millisecond) {
			running, _ := exec.Command("pgrep", "-fl", regexp.QuoteMeta(f.remote())).Output()
			if len(running) == 0 {
				return
			}
			if time.Now().After(deadline) {
				t.Errorf("still running on the other Mac: %s", running)
				return
			}
		}
	})
	f.env = append(outsideMake(), "PATH="+bin+":"+os.Getenv("PATH"), "FIXTURE="+dir, "FIXTURE_TEST="+test, "FIXTURE_BINARIES="+filepath.Dir(entryBinary), "SCIA_TOOLS_ROOT="+f.root, "SCIA_STEP_LOG=", "SCIA_REMOTE_TEST=")
	f.git("init", "-q", "-b", "main")
	f.git("config", "user.name", "Workflow test")
	f.git("config", "user.email", "workflow@example.invalid")
	f.git("add", ".")
	f.git("commit", "-qm", "fixture")
	f.write(".git/scia-remote-test.conf", fixtureConfig)
	return f
}

// outsideMake は、テストを走らせたmakeが、引数とSIMなどの変数を渡す環境変数を除いて返す。
func outsideMake() []string {
	return slices.DeleteFunc(os.Environ(), func(variable string) bool {
		name, _, _ := strings.Cut(variable, "=")
		return slices.Contains([]string{"MAKEFLAGS", "MFLAGS", "MAKELEVEL", "MAKEOVERRIDES", "SIM", "ONLY", "TEST_DESTINATION"}, name)
	})
}
func (f fixture) write(name, contents string) {
	f.t.Helper()
	path := filepath.Join(f.root, name)
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(contents), 0644); err != nil {
		f.t.Fatal(err)
	}
}

// copyMakefile は、本物のMakefileを、手元のworktreeに置く。
func (f fixture) copyMakefile() {
	f.t.Helper()
	_, file, _, _ := runtime.Caller(0)
	data, err := os.ReadFile(filepath.Join(filepath.Dir(file), "../../../Makefile"))
	if err != nil {
		f.t.Fatal(err)
	}
	f.write("Makefile", string(data))
}
func (f fixture) git(args ...string) string {
	f.t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = f.root
	data, err := cmd.CombinedOutput()
	if err != nil {
		f.t.Fatalf("git %v: %v: %s", args, err, data)
	}
	return strings.TrimSpace(string(data))
}

// set は、偽のコマンドの動きを変えるファイルを置く。
func (f fixture) set(name, contents string) {
	f.t.Helper()
	if err := os.WriteFile(filepath.Join(f.dir, name), []byte(contents), 0644); err != nil {
		f.t.Fatal(err)
	}
}
func (f fixture) read(name string) string {
	data, _ := os.ReadFile(filepath.Join(f.dir, name))
	return string(data)
}
func (f fixture) has(name string) bool { return exists(filepath.Join(f.dir, name)) }

// remote は、別のMacの置き場のパス。
func (f fixture) remote(parts ...string) string {
	return filepath.Join(append([]string{f.dir, "home/scia"}, parts...)...)
}

type run struct {
	cmd            *exec.Cmd
	stdout, stderr bytes.Buffer
	done           chan struct{}
	code           int
}

func (f fixture) start(dir string, args ...string) *run {
	f.t.Helper()
	r := &run{cmd: exec.Command(entryBinary, args...), done: make(chan struct{})}
	r.cmd.Dir, r.cmd.Env = filepath.Join(f.root, dir), f.env
	f.launch(r)
	return r
}
func (f fixture) launch(r *run) {
	f.t.Helper()
	r.cmd.Stdout, r.cmd.Stderr = &r.stdout, &r.stderr
	if err := r.cmd.Start(); err != nil {
		f.t.Fatal(err)
	}
	go func() {
		r.code = tool.Code(r.cmd.Wait())
		close(r.done)
	}()
	f.t.Cleanup(func() {
		select {
		case <-r.done:
			return
		default:
		}
		// 落ちたテストが待たせていた入口や偽のコマンドは、シェルだけを止めても動き続け、出力も閉じない。
		running := tool.Descendants(r.cmd.Process.Pid)
		_ = r.cmd.Process.Kill()
		tool.Kill(running)
		<-r.done
	})
}
func (f fixture) wait(r *run) *run {
	f.t.Helper()
	select {
	case <-r.done:
	case <-time.After(60 * time.Second):
		f.t.Fatalf("did not finish: %v", r.cmd.Args)
	}
	return r
}

// run は、入口を走らせ、別のMacが枠を空けるまで待つ。
func (f fixture) run(dir string, args ...string) *run {
	f.t.Helper()
	r := f.wait(f.start(dir, args...))
	f.settle()
	return r
}

// settle は、終わった依頼のworkerが、片付けを終えて枠を空けるまで待つ。待たないと、次の依頼がほかの枠で走ることがある。
func (f fixture) settle() {
	f.t.Helper()
	f.until("the other Mac to clean up", func() bool {
		workers, _ := exec.Command("pgrep", "-f", regexp.QuoteMeta(f.remote("workers")+"/")).Output()
		// まだ終わっていない依頼のworkerは、手元の入口から起動したsshの下にいる。
		connected := tool.Descendants(os.Getpid())
		return !slices.ContainsFunc(strings.Fields(string(workers)), func(pid string) bool {
			return !slices.ContainsFunc(connected, func(p tool.Process) bool { return strconv.Itoa(p.PID) == pid })
		})
	})
}
func (f fixture) expect(r *run, code int) {
	f.t.Helper()
	if r.code != code {
		f.t.Fatalf("%v: exit %d, want %d\nstdout: %s\nstderr: %s", r.cmd.Args[1:], r.code, code, r.stdout.String(), r.stderr.String())
	}
}
func (f fixture) until(what string, condition func() bool) {
	f.t.Helper()
	for deadline := time.Now().Add(60 * time.Second); !condition(); time.Sleep(10 * time.Millisecond) {
		if time.Now().After(deadline) {
			f.t.Fatalf("waiting for %s", what)
		}
	}
}

// locked は、このMacの枠を、誰かが使っているかを返す。
func (f fixture) locked(name string) bool {
	f.t.Helper()
	lock, err := tool.Lock(f.t.Context(), filepath.Join(f.root, ".git/scia-test-slots", name+".lock"), 0)
	if tool.Code(err) == remotejob.ExitBusy {
		return true
	}
	if err != nil {
		f.t.Fatal(err)
	}
	lock.Close()
	return false
}

// occupy は、別のMacの枠を、ほかの依頼が使っている状態にする。返す関数で空ける。
func (f fixture) occupy(names ...string) func() {
	f.t.Helper()
	if err := os.MkdirAll(f.remote(), 0755); err != nil {
		f.t.Fatal(err)
	}
	var locks []*os.File
	for _, name := range names {
		// 前の依頼は、結果を返したあとの片付けの間、枠を持っている。
		lock, err := tool.Lock(f.t.Context(), f.remote(name+".lock"), 30*time.Second)
		if err != nil {
			f.t.Fatal(err)
		}
		locks = append(locks, lock)
	}
	return func() {
		for _, lock := range locks {
			lock.Close()
		}
	}
}
