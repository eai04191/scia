package scenario

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"scia.tools/internal/buildutil"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

func exists(path string) bool { _, err := os.Stat(path); return err == nil }
func (r runner) certs() error {
	for _, name := range []string{"ca", "certs"} {
		if err := os.MkdirAll(filepath.Join(r.home, name), 0755); err != nil {
			return err
		}
	}
	if exists(filepath.Join(r.home, "certs/cert.pem")) {
		return nil
	}
	log("認証局と証明書を作る")
	cmd := exec.Command("mkcert", "-cert-file", filepath.Join(r.home, "certs/cert.pem"), "-key-file", filepath.Join(r.home, "certs/key.pem"), host)
	cmd.Env = append(os.Environ(), "CAROOT="+filepath.Join(r.home, "ca"))
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.Wait(cmd)
}
func randomHex(size int) (string, error) {
	data := make([]byte, size)
	if _, err := rand.Read(data); err != nil {
		return "", err
	}
	return hex.EncodeToString(data), nil
}
func (r runner) environment() error {
	path := filepath.Join(r.home, "env.production")
	if exists(path) {
		return nil
	}
	log("Mastodonの秘密の値を作る")
	text := "LOCAL_DOMAIN=" + host + "\nRAILS_ENV=production\nNODE_ENV=production\nREDIS_HOST=redis\nREDIS_PORT=6379\nDB_HOST=db\nDB_USER=postgres\nDB_NAME=mastodon_production\nDB_PASS=\nDB_PORT=5432\nES_ENABLED=false\nSMTP_DELIVERY_METHOD=test\nSMTP_FROM_ADDRESS=notifications@" + host + "\n"
	for _, key := range []string{"SECRET_KEY_BASE", "ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY", "ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT", "ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY"} {
		size := 32
		if key == "SECRET_KEY_BASE" {
			size = 64
		}
		value, err := randomHex(size)
		if err != nil {
			return err
		}
		text += key + "=" + value + "\n"
	}
	if err := os.WriteFile(path+".tmp", []byte(text), 0600); err != nil {
		return err
	}
	if err := os.Rename(path+".tmp", path); err != nil {
		return err
	}
	data, err := r.composeOutput("run", "--rm", "--no-deps", "-T", "web", "bundle", "exec", "rake", "mastodon:webpush:generate_vapid_key")
	var keys []string
	for _, line := range strings.Split(string(data), "\n") {
		if strings.HasPrefix(line, "VAPID_") {
			keys = append(keys, line)
		}
	}
	if err != nil || len(keys) == 0 {
		os.Remove(path)
		return fmt.Errorf("scenario: VAPIDの鍵を作れなかった")
	}
	return os.WriteFile(path, []byte(text+strings.Join(keys, "\n")+"\n"), 0600)
}
func (r runner) ensureDevice() (string, error) {
	id, err := deviceID()
	if err != nil || id != "" {
		return id, err
	}
	data, err := tool.Output("xcrun", "simctl", "list", "runtimes", "-j")
	if err != nil {
		return "", err
	}
	var list struct {
		Runtimes []struct {
			Platform, Version, Identifier string
			IsAvailable                   bool
		}
	}
	if err := json.Unmarshal(data, &list); err != nil {
		return "", err
	}
	selected, version := "", []int(nil)
	for _, r := range list.Runtimes {
		v := buildutil.Version(r.Version)
		if r.Platform == "iOS" && r.IsAvailable && (selected == "" || buildutil.Newer(v, version)) {
			selected = r.Identifier
			version = v
		}
	}
	if selected == "" {
		return "", fmt.Errorf("scenario: 使えるiOSのランタイムがない")
	}
	log("端末を作る: %s (%s)", deviceName, selected)
	data, err = tool.Output("xcrun", "simctl", "create", deviceName, "com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro", selected)
	return strings.TrimSpace(string(data)), err
}
func (r runner) slim(id string) error {
	if err := boot(id); err != nil {
		return err
	}
	data, err := tool.Output("simslim", "status", id)
	if err == nil && regexp.MustCompile(`(?m)^[^:]+: [1-9][0-9]*/[0-9]+ managed launchd labels disabled`).Match(data) {
		return nil
	}
	log("使わないサービスを止める（写真は残す）")
	return tool.Run("simslim", "on", id, "--except", "photos")
}
func (r runner) keyboard(id string) error {
	if err := boot(id); err != nil {
		return err
	}
	if err := r.softwareKeyboard(id); err != nil {
		return err
	}
	data, _ := exec.Command("xcrun", "simctl", "spawn", id, "defaults", "read", "-g", "AppleKeyboards").Output()
	if strings.NewReplacer(" ", "", "\n", "").Replace(string(data)) == `("en_US@sw=QWERTY;hw=Automatic")` {
		return nil
	}
	log("キーボードを英語だけにする")
	for _, args := range [][]string{{"-g", "AppleKeyboards"}, {"com.apple.keyboard.preferences", "KeyboardsCurrentAndNext"}} {
		command := append([]string{"simctl", "spawn", id, "defaults", "write"}, args...)
		command = append(command, "-array", "en_US@sw=QWERTY;hw=Automatic")
		if err := tool.Run("xcrun", command...); err != nil {
			return err
		}
	}
	if err := shutdown(id); err != nil {
		return err
	}
	return boot(id)
}
func (r runner) trusted(id string) (bool, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return false, err
	}
	store := filepath.Join(home, "Library/Developer/CoreSimulator/Devices", id, "data/private/var/protected/trustd/private/TrustStore.sqlite3")
	if !exists(store) {
		return false, nil
	}
	data, err := os.ReadFile(filepath.Join(r.home, "ca/rootCA.pem"))
	if err != nil {
		return false, err
	}
	block, _ := pem.Decode(data)
	if block == nil {
		return false, fmt.Errorf("invalid root certificate")
	}
	fingerprint := strings.ToUpper(fmt.Sprintf("%x", sha256.Sum256(block.Bytes)))
	data, err = tool.Output("sqlite3", "file:"+store+"?mode=ro", "select count(*) from tsettings where hex(sha256) = '"+fingerprint+"'")
	return strings.TrimSpace(string(data)) == "1", err
}
func (r runner) rootCert(id string) error {
	trusted, err := r.trusted(id)
	if err != nil {
		return err
	}
	if trusted {
		return nil
	}
	log("端末にシナリオの認証局を入れる")
	if err := boot(id); err != nil {
		return err
	}
	if err := tool.Run("xcrun", "simctl", "keychain", id, "add-root-cert", filepath.Join(r.home, "ca/rootCA.pem")); err != nil {
		return err
	}
	if err := shutdown(id); err != nil {
		return err
	}
	if err := boot(id); err != nil {
		return err
	}
	trusted, err = r.trusted(id)
	if err != nil {
		return err
	}
	if !trusted {
		return fmt.Errorf("scenario: 入れた認証局が、端末を起動し直すと消えた")
	}
	return nil
}
func (r runner) login(id string) error {
	log("端末のSciaでyouとしてログインする")
	if err := boot(id); err != nil {
		return err
	}
	if err := tool.Run("xcrun", "simctl", "keychain", id, "reset"); err != nil {
		return err
	}
	if err := r.reinstall(id); err != nil {
		return err
	}
	if err := quiet("xcrun", "simctl", "launch", id, bundle); err != nil {
		return err
	}
	if err := waitLabel(id, "mastodon.social", "TextField"); err != nil {
		return err
	}
	for _, args := range [][]string{{"tap", "--value", "mastodon.social", "--element-type", "TextField", "--tap-style", "physical"}, {"type", host}, {"tap", "--label", "ログイン", "--element-type", "PopUpButton", "--tap-style", "physical"}} {
		if err := quiet("axe", append(args, "--udid", id)...); err != nil {
			return err
		}
	}
	if err := tapUntilGone(id, "続ける", "Button"); err != nil {
		return err
	}
	// サインインのページは全体のAXツリーに出ないため、iPhone 16 Proの点のラベルを確かめてから選択する。
	for _, step := range []struct{ x, y, label, text string }{{"201", "544", "メールアドレス", "you@" + host}, {"93", "512", "次へ", password}, {"201", "386", "ログイン", ""}, {"201", "593", "今はしない", ""}, {"103", "594", "承認", ""}} {
		if err := waitPoint(id, step.x, step.y, step.label); err != nil {
			return err
		}
		if err := tapPoint(id, step.x, step.y); err != nil {
			return err
		}
		if step.text != "" {
			if err := quiet("axe", "type", step.text, "--udid", id); err != nil {
				return err
			}
		}
	}
	if err := waitLabel(id, "ホーム", "Heading"); err != nil {
		return err
	}
	return tool.Run("xcrun", "simctl", "terminate", id, bundle)
}
func (r runner) snapshot(id string) error {
	key, err := r.snapshotKey()
	if err != nil {
		return err
	}
	keyPath := filepath.Join(r.home, "snapshot/key")
	old, _ := os.ReadFile(keyPath)
	oldID, _ := os.ReadFile(filepath.Join(r.home, "snapshot/udid"))
	info, statErr := os.Stat(keyPath)
	if statErr == nil && strings.TrimSpace(string(old)) == key && strings.TrimSpace(string(oldID)) == id && time.Since(info.ModTime()) < 7*24*time.Hour {
		return nil
	}
	log("空のデータから立てて流し込み、スナップショットを作る")
	if err := r.compose("down", "--remove-orphans"); err != nil {
		return err
	}
	for _, name := range []string{"data", "snapshot"} {
		if err := os.RemoveAll(filepath.Join(r.home, name)); err != nil {
			return err
		}
	}
	for _, name := range []string{"postgres", "redis", "system"} {
		if err := os.MkdirAll(filepath.Join(r.home, "data", name), 0755); err != nil {
			return err
		}
	}
	for _, args := range [][]string{{"up", "-d", "--wait", "db", "redis"}, {"run", "--rm", "-T", "web", "bundle", "exec", "rails", "db:setup"}, {"up", "-d", "--wait", "sidekiq"}, {"run", "--rm", "-T", "-e", "SCENARIO_PASSWORD=" + password, "web", "bin/rails", "runner", "/seed/seed.rb"}, {"up", "-d", "--wait"}} {
		if err := r.compose(args...); err != nil {
			return err
		}
	}
	if err := r.login(id); err != nil {
		return err
	}
	// Redisがデータを書き終えてからアーカイブする。
	if err := r.compose("down"); err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Join(r.home, "snapshot"), 0755); err != nil {
		return err
	}
	if err := tool.Run("tar", "-cf", filepath.Join(r.home, "snapshot/data.tar"), "-C", filepath.Join(r.home, "data"), "."); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(r.home, "snapshot/udid"), []byte(id+"\n"), 0644); err != nil {
		return err
	}
	return os.WriteFile(keyPath, []byte(key+"\n"), 0644)
}
func (r runner) reach(id string) error {
	probe := filepath.Join(r.home, "bin/reach")
	source := filepath.Join(r.dir, "reach.swift")
	binary, err := os.Stat(probe)
	src, sourceErr := os.Stat(source)
	if sourceErr != nil {
		return sourceErr
	}
	if err != nil || binary.Mode()&0111 == 0 || src.ModTime().After(binary.ModTime()) {
		log("確認のプログラムをビルドする")
		if err := os.MkdirAll(filepath.Dir(probe), 0755); err != nil {
			return err
		}
		version, err := tool.Output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
		if err != nil {
			return err
		}
		arch := runtime.GOARCH
		if arch == "amd64" {
			arch = "x86_64"
		}
		if err := tool.Run("xcrun", "-sdk", "iphonesimulator", "swiftc", "-target", arch+"-apple-ios"+strings.TrimSpace(string(version))+"-simulator", "-o", probe, source); err != nil {
			return err
		}
	}
	if err := boot(id); err != nil {
		return err
	}
	log("端末の中から https://%s/api/v2/instance に届くか確かめる", host)
	if err := quiet("xcrun", "simctl", "spawn", id, probe, "https://"+host+"/api/v2/instance"); err != nil {
		return fmt.Errorf("scenario: 端末の中からMastodonに届かなかった: %w", err)
	}
	return nil
}
func (r runner) verifyLogin(id string) error {
	log("入れ直したSciaが、ログインした状態でホームにyouの投稿を出すか確かめる")
	ok, err := r.loggedIn(id)
	if err != nil {
		return err
	}
	if ok {
		return nil
	}
	log("ログインした状態で始まらなかったので、ログインし直してスナップショットを作り直す")
	if err := os.Remove(filepath.Join(r.home, "snapshot/key")); err != nil && !os.IsNotExist(err) {
		return err
	}
	if err := r.snapshot(id); err != nil {
		return err
	}
	if err := r.restore(); err != nil {
		return err
	}
	ok, err = r.loggedIn(id)
	if err != nil {
		return err
	}
	if !ok {
		return fmt.Errorf("scenario: ログインし直しても、Sciaがログインした状態で始まらなかった")
	}
	return nil
}
func (r runner) setup() error {
	for _, name := range []string{"docker", "mkcert", "simslim", "xcrun", "sqlite3", "axe"} {
		if _, err := exec.LookPath(name); err != nil {
			return fmt.Errorf("scenario: %s が見つからない", name)
		}
	}
	if exec.Command("docker", "info").Run() != nil {
		return fmt.Errorf("scenario: Dockerにつながらない。OrbStackかDocker Desktopを起動する")
	}
	if err := r.certs(); err != nil {
		return err
	}
	if err := r.environment(); err != nil {
		return err
	}
	id, err := r.ensureDevice()
	if err != nil {
		return err
	}
	for _, step := range []func(string) error{r.slim, r.keyboard, r.rootCert, r.snapshot} {
		if err := step(id); err != nil {
			return err
		}
	}
	if err := r.restore(); err != nil {
		return err
	}
	for _, step := range []func(string) error{r.reach, r.verifyLogin, shutdown} {
		if err := step(id); err != nil {
			return err
		}
	}
	log("準備できた: %s (%s)、https://%s", deviceName, id, host)
	return nil
}
func Setup(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("使い方: Tools/run scenario-setup <Scia.appのパス>")
	}
	r, err := newRunner(args[0])
	if err != nil {
		return err
	}
	return r.setup()
}
