package sim

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/simcache"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"time"
)

func envSeconds(name string, otherwise int64) (int64, error) {
	value := os.Getenv(name)
	if value == "" {
		return otherwise, nil
	}
	return strconv.ParseInt(value, 10, 64)
}
func (r runner) ensureSlim(sim string) error {
	if _, err := exec.LookPath("simslim"); err != nil {
		return fail("simslimがない。brew install mobai-app/tap/simslimで入れる")
	}
	d, err := findDevice(sim)
	if err != nil {
		return err
	}
	if exec.Command("simslim", "verify", d.UDID, "--except", "photos").Run() == nil {
		return nil
	}
	fmt.Fprintf(os.Stderr, "sim: %sの使わないサービスを止め直す（端末が再起動する）\n", sim)
	cmd := exec.Command("simslim", "on", d.UDID, "--except", "photos")
	cmd.Stdout = os.Stderr
	cmd.Stderr = os.Stderr
	if err := tool.WaitContext(r.ctx, cmd); err != nil {
		return fail("%sの使わないサービスを止められない", sim)
	}
	return nil
}
func (r runner) isolatePasteboard(sim string) error {
	d, err := findDevice(sim)
	if err != nil {
		return err
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	if err = r.run("defaults", "write", filepath.Join(home, "Library/Containers/com.apple.dt.Devices/Data/Library/Preferences/com.apple.dt.Devices"), "DevicePreferences", "-dict-add", d.UDID, "<dict><key>pasteboardSyncEnabled</key><false/></dict>"); err != nil {
		return fail("%sのクリップボードの同期を切れない", sim)
	}
	timeout, err := envSeconds("PASTEBOARD_TIMEOUT", 30)
	if err != nil {
		return err
	}
	started := r.now().Unix()
	for {
		cmd := exec.Command("xcrun", "simctl", "pbcopy", d.UDID)
		cmd.Stdin = strings.NewReader("")
		data, err := cmd.CombinedOutput()
		if err == nil {
			return nil
		}
		if !strings.Contains(string(data), "code=60") || r.now().Unix()-started >= timeout {
			fmt.Fprint(os.Stderr, string(data))
			return fail("%sのクリップボードを空にできない", sim)
		}
		if err = r.sleep(time.Second); err != nil {
			return err
		}
	}
}
func (r runner) acquire(args []string) error {
	wait := int64(540)
	want := ""
	for len(args) > 0 {
		if args[0] == "--wait" {
			if len(args) < 2 {
				return fail("--waitに秒数が必要")
			}
			var err error
			wait, err = strconv.ParseInt(args[1], 10, 64)
			if err != nil {
				return err
			}
			args = args[2:]
		} else {
			want = args[0]
			args = args[1:]
		}
	}
	sims, err := pool(false)
	if err != nil {
		return err
	}
	if want != "" && !slices.Contains(sims, want) {
		return fail("貸す端末にない: %s", want)
	}
	me, err := borrower()
	if err != nil {
		return err
	}
	var held []string
	for _, sim := range sims {
		holder, err := r.holder(sim)
		if err != nil {
			return err
		}
		if holder == me {
			held = append(held, sim)
		}
	}
	deadline := r.now().Unix() + wait
	for {
		var out string
		err = r.withGuard(func() error { var e error; out, e = r.acquireTry(me, want); return e })
		if err == nil {
			sim := out[:strings.LastIndex(out, " ")]
			release := func() {
				cleanup := r
				cleanup.ctx = context.WithoutCancel(r.ctx)
				_ = cleanup.withGuard(func() error { return cleanup.releaseOne(me, sim) })
			}
			if !slices.Contains(held, sim) {
				if err = simcache.Clean(os.Stderr, simcache.Simctl{Ctx: r.ctx}, sim, simcache.Limit); err != nil {
					release()
					return fail("%sのキャッシュを片付けられない: %v", sim, err)
				}
			}
			cmd := exec.Command("xcrun", "simctl", "bootstatus", sim, "-b")
			cmd.Stderr = os.Stderr
			if err = tool.WaitContext(r.ctx, cmd); err != nil {
				release()
				return fail("%sを起動できない", sim)
			}
			if !slices.Contains(held, sim) {
				if err = r.ensureSlim(sim); err != nil {
					release()
					return fail("%sを貸せない: %v", sim, err)
				}
			}
			if err = r.isolatePasteboard(sim); err != nil {
				release()
				return fail("%sのクリップボードをMacから切り離せない: %v", sim, err)
			}
			fmt.Println(out)
			return nil
		}
		if tool.Code(err) != 75 {
			return fail("借りられない（終了コード %d）: %v", tool.Code(err), err)
		}
		if wait != 0 && r.now().Unix() >= deadline {
			fmt.Fprintln(os.Stderr, "sim: 空いている端末がない。もう一度acquireして待つ")
			_ = r.status(os.Stderr)
			return tool.ExitCode(75)
		}
		if err = r.sleep(2 * time.Second); err != nil {
			return err
		}
	}
}
