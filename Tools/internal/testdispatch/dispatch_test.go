package testdispatch

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

func script(t *testing.T, path, body string) {
	t.Helper()
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0755); err != nil {
		t.Fatal(err)
	}
}
func TestLocalLeaseLifecycle(t *testing.T) {
	for _, tc := range []struct {
		name, held, lent string
		exit             int
		want             string
	}{
		{"borrowed", "", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"already held", "Scia 1", "Scia 1 ready", 0, "acquire --wait 0\n"},
		{"replaced expired lease", "Scia 2", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"failed test", "", "Scia 1 ready", 37, "acquire --wait 0\nrelease --numbered\n"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			t.Chdir(root)
			os.Mkdir("Tools", 0755)
			os.Mkdir("bin", 0755)
			t.Setenv("PATH", filepath.Join(root, "bin")+":"+os.Getenv("PATH"))
			t.Setenv("SCIA_STEP_LOG", filepath.Join(root, "steps"))
			t.Setenv("FIXTURE_HELD", tc.held)
			t.Setenv("FIXTURE_LENT", tc.lent)
			script(t, "Tools/run", `[ "$1" = sim ] || exit 90
shift
case "$1" in
leased) printf '%s\n' "$FIXTURE_HELD"; exit 0;;
acquire) printf '%s\n' "$FIXTURE_LENT";;
esac
printf '%s\n' "$*" >> operations`)
			script(t, "bin/make", "printf '%s\\n' \"$*\" >> make-args\nexit "+stringCode(tc.exit))
			d := dispatcher{ctx: context.Background(), target: "test"}
			if code := tool.Code(d.local()); code != tc.exit {
				t.Fatalf("exit %d", code)
			}
			data, err := os.ReadFile("operations")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != tc.want {
				t.Fatalf("operations: %q", data)
			}
			data, err = os.ReadFile("make-args")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != "--no-print-directory test-here SIM=Scia 1\n" {
				t.Fatalf("make: %q", data)
			}
		})
	}
}
func stringCode(n int) string {
	if n == 37 {
		return "37"
	}
	return "0"
}
func TestAcceptanceReleasesTicketAndSeparatesSteps(t *testing.T) {
	root := t.TempDir()
	ticket := filepath.Join(root, "ticket")
	os.WriteFile(ticket, nil, 0644)
	log := filepath.Join(root, "steps")
	t.Setenv("SCIA_STEP_LOG", log)
	d := dispatcher{}
	if err := d.acceptance(strings.NewReader("accepted\nscia-step\t100\tcheck\t3\tok\noutput\n"), "runner", ticket); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(ticket); !os.IsNotExist(err) {
		t.Fatal("ticket remains")
	}
	data, err := os.ReadFile(log)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "place\tremote runner\n100\tcheck\t3\tok\n" {
		t.Fatalf("steps: %q", data)
	}
}
func TestRefusalKeepsTicket(t *testing.T) {
	ticket := filepath.Join(t.TempDir(), "ticket")
	os.WriteFile(ticket, nil, 0644)
	if err := (dispatcher{}).acceptance(strings.NewReader(""), "runner", ticket); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(ticket); err != nil {
		t.Fatal("refusal removed ticket")
	}
}
func TestLegacyConfigExpansionAndArrays(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "config")
	t.Setenv("SCIA_CONFIG_TEST_KEY", "a key")
	os.WriteFile(path, []byte("SCIA_REMOTE_HOST=runner\nSCIA_REMOTE_KEY=\"$SCIA_CONFIG_TEST_KEY\"\nSCIA_REMOTE_SIMS=('Scia 1' 'Scia 2')\n"), 0600)
	conf, err := loadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if conf.host != "runner" || conf.key != "a key" || strings.Join(conf.sims, ",") != "Scia 1,Scia 2" {
		t.Fatalf("%+v", conf)
	}
}

func gitOutput(t *testing.T, args ...string) string {
	t.Helper()
	data, err := exec.Command("git", args...).CombinedOutput()
	if err != nil {
		t.Fatalf("git %v: %v: %s", args, err, data)
	}
	return strings.TrimSpace(string(data))
}

// 別のMacの代わりに、sshで渡されたコマンドを別のホームでそのまま走らせる。依頼を受けるworkerは、受け取った引数を残して決めた終了コードで終わる。
func remoteFixture(t *testing.T, workerExit string) (home string) {
	t.Helper()
	root := t.TempDir()
	home = t.TempDir()
	t.Chdir(root)
	for _, dir := range []string{"Tools", "bin", "DerivedData/tools", "DerivedData/checked"} {
		if err := os.MkdirAll(dir, 0755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", filepath.Join(root, "bin")+":"+os.Getenv("PATH"))
	t.Setenv("SCIA_TOOLS_ROOT", root)
	t.Setenv("SCIA_STEP_LOG", "")
	t.Setenv("SCIA_REMOTE_TEST", "")
	t.Setenv("SCIA_REMOTE_COPY", "")
	t.Setenv("SCIA_REMOTE_TICKET", "")
	t.Setenv("SCIA_REMOTE_QUIET", "")
	t.Setenv("SCIA_SLOT_QUEUED_AT", "")
	t.Setenv("FIXTURE_ROOT", root)
	t.Setenv("FIXTURE_HOME", home)
	t.Setenv("FIXTURE_EXIT", workerExit)
	script(t, "Tools/run", `printf '%s\n' "$*" >> "$FIXTURE_ROOT/DerivedData/tools-run"
[ "$*" = "check-stamp tree" ] && git write-tree`)
	script(t, "bin/make", `printf '%s\n' "$*" >> "$FIXTURE_ROOT/DerivedData/make-run"`)
	script(t, "bin/ssh", `for last; do :; done
HOME=$FIXTURE_HOME exec /bin/sh -c "$last"`)
	script(t, "bin/go", `while [ "$1" != -o ]; do shift; done
cat > "$2" <<'WORKER'
#!/bin/sh
printf '%s\n' "$@" > "$HOME/worker-args"
cat > "$HOME/worker-tree.tar"
[ "$FIXTURE_EXIT" = 75 ] || echo 組1で走らせます
exit "$FIXTURE_EXIT"
WORKER
chmod 700 "$2"`)
	gitOutput(t, "init", "-q", "-b", "main")
	gitOutput(t, "config", "user.name", "Workflow test")
	gitOutput(t, "config", "user.email", "workflow@example.invalid")
	if err := os.WriteFile(".gitignore", []byte("DerivedData/\nbin/\n"), 0644); err != nil {
		t.Fatal(err)
	}
	gitOutput(t, "add", ".")
	gitOutput(t, "commit", "-qm", "fixture")
	conf := "SCIA_REMOTE_HOST=runner\nSCIA_REMOTE_KEY=key\nSCIA_REMOTE_SIMS=('Scia Remote 1' 'Scia Remote 2')\n"
	if err := os.WriteFile(".git/scia-remote-test.conf", []byte(conf), 0600); err != nil {
		t.Fatal(err)
	}
	return home
}

func TestCoreTestsNeverRunLocallyNorRecordStamps(t *testing.T) {
	for _, tc := range []struct {
		name, workerExit string
		breakRemote      func(t *testing.T)
		want             int
	}{
		{name: "passed", workerExit: "0", want: 0},
		{name: "failed", workerExit: "2", want: 2},
		{name: "no free slot", workerExit: "75", want: 75},
		{name: "disconnected", workerExit: "255", want: 69},
		{name: "unreachable", workerExit: "0", want: 69, breakRemote: func(t *testing.T) { script(t, "bin/ssh", "exit 255") }},
		{name: "not configured", workerExit: "0", want: 75, breakRemote: func(t *testing.T) {
			if err := os.Remove(".git/scia-remote-test.conf"); err != nil {
				t.Fatal(err)
			}
		}},
		{name: "local only", workerExit: "0", want: 75, breakRemote: func(t *testing.T) { t.Setenv("SCIA_REMOTE_TEST", "local") }},
	} {
		t.Run(tc.name, func(t *testing.T) {
			remoteFixture(t, tc.workerExit)
			if tc.breakRemote != nil {
				tc.breakRemote(t)
			}
			if code := tool.Code(Run([]string{"remote", "test-core", "--filter", "BackoffTests"})); code != tc.want {
				t.Fatalf("exit %d, want %d", code, tc.want)
			}
			if data, err := os.ReadFile("DerivedData/make-run"); !os.IsNotExist(err) {
				t.Fatalf("ran make locally: %s %v", data, err)
			}
			if data, _ := os.ReadFile("DerivedData/tools-run"); strings.Contains(string(data), "record") {
				t.Fatalf("recorded a stamp: %s", data)
			}
			if _, err := os.Stat("DerivedData/checked"); err != nil {
				t.Fatalf("lost the app of the last check: %v", err)
			}
		})
	}
}

func TestCoreFiltersReachWorkerSeparately(t *testing.T) {
	for _, tc := range []struct {
		name string
		args []string
		want string
	}{
		{"all", nil, ""},
		{"special characters", []string{"--filter", `It's$|b (c)\."d"`}, `--filter 'It'"'"'s$|b (c)\."d"'`},
		{"several", []string{"--filter", "(?i)backoff", "--filter=BlurHashTests"}, `--filter '(?i)backoff' --filter 'BlurHashTests'`},
	} {
		t.Run(tc.name, func(t *testing.T) {
			home := remoteFixture(t, "0")
			if err := Run(append([]string{"remote", "test-core"}, tc.args...)); err != nil {
				t.Fatal(err)
			}
			data, err := os.ReadFile(filepath.Join(home, "worker-args"))
			if err != nil {
				t.Fatal(err)
			}
			args := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
			if len(args) != 10 || args[0] != "test-core" || args[7] != tc.want || args[8] != "Scia Remote 1" || args[9] != "Scia Remote 2" {
				t.Fatalf("worker arguments: %q", args)
			}
		})
	}
}

func TestRejectsArgumentsThatWouldRunSomethingElse(t *testing.T) {
	for _, args := range [][]string{
		{"dispatch", "test-core", "", ""},
		{"remote", "test-core", "BackoffTests"},
		{"remote", "test-core", "--only", "BackoffTests"},
		{"remote", "test-core", "--filter"},
		{"remote", "check", "--filter", "BackoffTests"},
	} {
		t.Run(strings.Join(args, " "), func(t *testing.T) {
			home := remoteFixture(t, "0")
			if err := Run(args); err == nil {
				t.Fatal("accepted")
			}
			if _, err := os.Stat(filepath.Join(home, "worker-args")); !os.IsNotExist(err) {
				t.Fatal("sent a request")
			}
			if _, err := os.Stat("DerivedData/make-run"); !os.IsNotExist(err) {
				t.Fatal("ran make locally")
			}
		})
	}
}
