package scenario

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/scenarioui"
	"scia.tools/internal/simdevices"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

const host = "mastodon.localhost"
const password = "scenario-password"
const bundle = "net.mizle.scia"
const deviceName = "Scia Scenario"

type runner struct{ home, dir, app string }

func newRunner(app string) (runner, error) {
	home := os.Getenv("SCIA_SCENARIO_HOME")
	if home == "" {
		h, err := os.UserHomeDir()
		if err != nil {
			return runner{}, err
		}
		home = filepath.Join(h, "scia-scenario")
	}
	if err := os.Setenv("SCENARIO_HOME", home); err != nil {
		return runner{}, err
	}
	if info, err := os.Stat(app); err != nil || !info.IsDir() {
		return runner{}, fmt.Errorf("scenario: %s がない", app)
	}
	return runner{home, tool.Path("Tools/scenario"), app}, nil
}
func log(format string, args ...any) { fmt.Fprintf(os.Stderr, "scenario: "+format+"\n", args...) }
func (r runner) compose(args ...string) error {
	return tool.Run("docker", append([]string{"compose", "-f", filepath.Join(r.dir, "compose.yml")}, args...)...)
}
func (r runner) composeOutput(args ...string) ([]byte, error) {
	return tool.Output("docker", append([]string{"compose", "-f", filepath.Join(r.dir, "compose.yml")}, args...)...)
}
func quiet(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stderr = os.Stderr
	return tool.Wait(cmd)
}
func (r runner) snapshotKey() (string, error) {
	hash := sha256.New()
	for _, path := range []string{filepath.Join(r.dir, "compose.yml"), filepath.Join(r.dir, "seed/seed.rb"), filepath.Join(r.home, "env.production")} {
		data, err := os.ReadFile(path)
		if err != nil {
			return "", err
		}
		hash.Write(data)
	}
	fmt.Fprintln(hash, password)
	return fmt.Sprintf("%x", hash.Sum(nil)), nil
}
func (r runner) restore() error {
	log("Mastodonのデータをスナップショットに戻す")
	if err := r.compose("down", "--remove-orphans"); err != nil {
		return err
	}
	data := filepath.Join(r.home, "data")
	if err := os.RemoveAll(data); err != nil {
		return err
	}
	if err := os.MkdirAll(data, 0755); err != nil {
		return err
	}
	if err := tool.Run("tar", "-xf", filepath.Join(r.home, "snapshot/data.tar"), "-C", data); err != nil {
		return err
	}
	return r.compose("up", "-d", "--wait")
}

type device = simdevices.Device

func devices() ([]device, error) {
	data, err := tool.Output("xcrun", "simctl", "list", "devices", "-j")
	if err != nil {
		return nil, err
	}
	return simdevices.Read(data)
}
func deviceID() (string, error) {
	list, err := devices()
	if err != nil {
		return "", err
	}
	var ids []string
	for _, d := range list {
		if d.Name == deviceName && (d.IsAvailable == nil || *d.IsAvailable) {
			ids = append(ids, d.UDID)
		}
	}
	return strings.Join(ids, "\n"), nil
}
func deviceState(id string) (string, error) {
	list, err := devices()
	if err != nil {
		return "", err
	}
	for _, d := range list {
		if d.UDID == id {
			return d.State, nil
		}
	}
	return "", nil
}
func boot(id string) error {
	state, err := deviceState(id)
	if err != nil {
		return err
	}
	if state != "Booted" {
		if err := tool.Run("xcrun", "simctl", "boot", id); err != nil {
			return err
		}
	}
	return quiet("xcrun", "simctl", "bootstatus", id, "-b")
}
func shutdown(id string) error {
	state, err := deviceState(id)
	if err != nil {
		return err
	}
	if state == "Shutdown" {
		return nil
	}
	return tool.Run("xcrun", "simctl", "shutdown", id)
}
func (r runner) reinstall(id string) error {
	if exec.Command("xcrun", "simctl", "get_app_container", id, bundle).Run() == nil {
		if err := tool.Run("xcrun", "simctl", "uninstall", id, bundle); err != nil {
			return err
		}
	}
	return tool.Run("xcrun", "simctl", "install", id, r.app)
}
func describe(id string, point ...string) ([]byte, error) {
	args := []string{"describe-ui", "--udid", id}
	if len(point) > 0 {
		args = append(args, "--point", strings.Join(point, ","))
	}
	return exec.Command("axe", args...).Output()
}
func query(data []byte, args ...string) bool {
	_, code := scenarioui.Query(data, args)
	return code == 0
}
func (r runner) loggedIn(id string) (bool, error) {
	if err := r.reinstall(id); err != nil {
		return false, err
	}
	if err := quiet("xcrun", "simctl", "launch", id, bundle); err != nil {
		return false, err
	}
	ok := false
	for end := time.Now().Add(30 * time.Second); time.Now().Before(end); {
		tree, _ := describe(id)
		if query(tree, "contains", "はじめての投稿です") {
			ok = true
			break
		}
		if query(tree, "has", "mastodon.social", "TextField") {
			break
		}
		time.Sleep(time.Second)
	}
	return ok, tool.Run("xcrun", "simctl", "terminate", id, bundle)
}
func (r runner) softwareKeyboard(id string) error {
	return quiet("swift", filepath.Join(r.dir, "../sim-keyboard.swift"), id, "software")
}
func waitLabel(id, label, kind string) error {
	for end := time.Now().Add(30 * time.Second); time.Now().Before(end); {
		data, _ := describe(id)
		if query(data, "has", label, kind) {
			return nil
		}
		time.Sleep(time.Second)
	}
	return fmt.Errorf("scenario: 30秒待っても「%s」が出なかった", label)
}
func waitPoint(id, x, y, label string) error {
	for end := time.Now().Add(30 * time.Second); time.Now().Before(end); {
		data, _ := describe(id, x, y)
		got, code := scenarioui.Query(data, []string{"label"})
		if code == 0 && strings.TrimSuffix(got, "\n") == label {
			return nil
		}
		time.Sleep(time.Second)
	}
	return fmt.Errorf("scenario: 30秒待っても(%s,%s)に「%s」が出なかった", x, y, label)
}
func tapPoint(id, x, y string) error {
	return quiet("axe", "tap", "-x", x, "-y", y, "--tap-style", "physical", "--udid", id)
}
func tapUntilGone(id, label, kind string) error {
	end := time.Now().Add(30 * time.Second)
	if err := waitLabel(id, label, kind); err != nil {
		return err
	}
	for time.Now().Before(end) {
		data, err := describe(id)
		if err != nil || !json.Valid(data) {
			time.Sleep(time.Second)
			continue
		}
		if !query(data, "has", label, kind) {
			return nil
		}
		_ = quiet("axe", "tap", "--label", label, "--element-type", kind, "--tap-style", "physical", "--udid", id)
		time.Sleep(2 * time.Second)
	}
	return fmt.Errorf("scenario: 30秒タップしても「%s」が消えなかった", label)
}
