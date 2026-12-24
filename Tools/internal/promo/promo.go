package promo

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"regexp"
	"scia.tools/internal/sim"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"time"
)

const bundle = "net.mizle.scia.promo"

type runner struct {
	ctx         context.Context
	device, log string
}

func (r runner) command(quiet bool, name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stderr = os.Stderr
	if !quiet {
		cmd.Stdout = os.Stdout
	}
	return tool.WaitContext(r.ctx, cmd)
}
func (r runner) output(name string, args ...string) (string, error) {
	var out strings.Builder
	cmd := exec.Command(name, args...)
	cmd.Stdout = &out
	cmd.Stderr = os.Stderr
	err := tool.WaitContext(r.ctx, cmd)
	return strings.TrimSpace(out.String()), err
}
func baseArgs(destination string) []string {
	return []string{"-project", "Scia.xcodeproj", "-scheme", "SciaPromo", "-xcconfig", "Config/Promo.xcconfig", "-destination", destination, "-derivedDataPath", "DerivedData/Promo"}
}
func (r runner) build(destination string, extra ...string) error {
	return r.command(false, "xcodebuild", append(append(baseArgs(destination), extra...), "build-for-testing", "-quiet")...)
}
func (r runner) test(destination, name string, extra ...string) error {
	f, err := os.Create(r.log)
	if err != nil {
		return err
	}
	defer f.Close()
	args := append(baseArgs(destination), extra...)
	args = append(args, "-collect-test-diagnostics", "never", "test-without-building", "-only-testing:"+name)
	cmd := exec.Command("xcodebuild", args...)
	cmd.Stdout = f
	cmd.Stderr = f
	if err := tool.WaitContext(r.ctx, cmd); err != nil {
		data, readErr := os.ReadFile(r.log)
		if readErr != nil {
			return readErr
		}
		lines := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
		fmt.Fprintln(os.Stderr, strings.Join(lines[max(0, len(lines)-30):], "\n"))
		return fmt.Errorf("シナリオが失敗した。全体は%s: %w", r.log, err)
	}
	return nil
}
func (r runner) appearance() (func(), error) {
	appearance, err := r.output("xcrun", "simctl", "ui", r.device, "appearance")
	if err != nil {
		return nil, err
	}
	restored := false
	restore := func() {
		if restored {
			return
		}
		restored = true
		cleanup := r
		cleanup.ctx = context.Background()
		_ = cleanup.command(false, "xcrun", "simctl", "status_bar", r.device, "clear")
		_ = cleanup.command(false, "xcrun", "simctl", "ui", r.device, "appearance", appearance)
	}
	if err := r.command(false, "xcrun", "simctl", "ui", r.device, "appearance", "light"); err != nil {
		restore()
		return nil, err
	}
	if err := r.command(false, "xcrun", "simctl", "status_bar", r.device, "override", "--time", "9:41", "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--operatorName", "", "--batteryState", "discharging", "--batteryLevel", "100"); err != nil {
		restore()
		return nil, err
	}
	_ = r.command(true, "xcrun", "simctl", "terminate", r.device, bundle)
	return restore, nil
}
func markers(text string) (float64, float64, bool) {
	now, u, start, end := 0.0, 0.0, 0.0, 0.0
	runs := 0
	inside, hasStart, hasEnd := false, false, false
	for _, line := range strings.Split(text, "\n") {
		if _, value, ok := strings.Cut(line, "pts_time:"); ok {
			fields := strings.Fields(value)
			if len(fields) > 0 {
				now, _ = strconv.ParseFloat(fields[0], 64)
			}
		}
		if _, value, ok := strings.Cut(line, "lavfi.signalstats.UAVG="); ok {
			u, _ = strconv.ParseFloat(strings.TrimSpace(value), 64)
		}
		if _, value, ok := strings.Cut(line, "lavfi.signalstats.VAVG="); ok {
			v, _ := strconv.ParseFloat(strings.TrimSpace(value), 64)
			marked := u > 180 && v > 200
			if marked && !inside {
				inside = true
				runs++
				if runs == 2 {
					end = now
					hasEnd = true
				}
			}
			if !marked && inside {
				inside = false
				if runs == 1 {
					start = now
					hasStart = true
				}
			}
		}
	}
	return start, end, hasStart && hasEnd
}
func (r runner) simulator(test, output string) error {
	destination, err := sim.Destination(r.device)
	if err != nil {
		return err
	}
	if err := r.command(true, "xcrun", "simctl", "bootstatus", r.device, "-b"); err != nil {
		return err
	}
	if err := r.build(destination); err != nil {
		return err
	}
	restore, err := r.appearance()
	if err != nil {
		return err
	}
	defer restore()
	dir, err := os.MkdirTemp("", "scia-record-")
	if err != nil {
		return err
	}
	raw := filepath.Join(dir, "raw.mov")
	log, err := os.CreateTemp("", "scia-recorder-")
	if err != nil {
		return err
	}
	defer log.Close()
	recorder := exec.Command("xcrun", "simctl", "io", r.device, "recordVideo", "--codec=h264", "--force", raw)
	recorder.Stderr = log
	recorder.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	if err := recorder.Start(); err != nil {
		return err
	}
	stopped := false
	stop := func() {
		if !stopped {
			_ = recorder.Process.Signal(syscall.SIGINT)
			_ = recorder.Wait()
			stopped = true
		}
	}
	defer stop()
	started := false
	for i := 0; i < 100; i++ {
		data, err := os.ReadFile(log.Name())
		if err != nil {
			return err
		}
		if strings.Contains(string(data), "Recording started") {
			started = true
			break
		}
		timer := time.NewTimer(50 * time.Millisecond)
		select {
		case <-r.ctx.Done():
			timer.Stop()
			return context.Cause(r.ctx)
		case <-timer.C:
		}
	}
	if !started {
		data, _ := os.ReadFile(log.Name())
		return fmt.Errorf("録画が始まらない: %s", data)
	}
	if err := r.test(destination, "SciaUITests/"+test); err != nil {
		return err
	}
	stop()
	restore()
	data, err := r.output("ffmpeg", "-v", "error", "-i", raw, "-vf", "crop=200:200:500:1200,signalstats,metadata=print:file=-", "-f", "null", "-")
	if err != nil {
		return err
	}
	start, end, ok := markers(data)
	if !ok {
		return fmt.Errorf("録画の中に、始めと終わりの目印が見つからない。元の録画は%s", raw)
	}
	return r.command(false, "ffmpeg", "-v", "error", "-y", "-i", raw, "-ss", strconv.FormatFloat(start, 'g', -1, 64), "-to", strconv.FormatFloat(end, 'g', -1, 64), "-vf", "fps=60", "-c:v", "libx264", "-preset", "slow", "-crf", "12", "-pix_fmt", "yuv420p", "-an", output)
}
func (r runner) physical(test, output, id string) error {
	destination := "platform=iOS,id=" + id
	if err := r.build(destination, "-allowProvisioningUpdates"); err != nil {
		return err
	}
	if err := r.test(destination, "SciaUITests/"+test, "-allowProvisioningUpdates"); err != nil {
		return err
	}
	return r.command(true, "xcrun", "devicectl", "device", "copy", "from", "--device", id, "--domain-type", "appDataContainer", "--domain-identifier", bundle, "--source", "Documents/Promo/promo.mp4", "--destination", output)
}
func signalContext() (context.Context, func()) {
	ctx, cancel := context.WithCancelCause(context.Background())
	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGINT, syscall.SIGTERM, syscall.SIGHUP)
	go func() {
		select {
		case s := <-signals:
			cancel(tool.ExitCode(128 + int(s.(syscall.Signal))))
		case <-ctx.Done():
		}
	}()
	return ctx, func() { signal.Stop(signals); cancel(nil) }
}
func Record(args []string) error {
	if len(args) != 3 {
		return fmt.Errorf("promo-record: 使い方: Tools/run promo-record '<端末の名前>' <シナリオのテスト> <出力の.mp4>")
	}
	ctx, cleanup := signalContext()
	defer cleanup()
	log, err := os.CreateTemp("", "scia-promo-test-")
	if err != nil {
		return err
	}
	log.Close()
	r := runner{ctx, args[0], log.Name()}
	devices, err := r.output("xcrun", "simctl", "list", "devices")
	if err != nil {
		return err
	}
	if strings.Contains(devices, "    "+r.device+" (") {
		err = r.simulator(args[1], args[2])
	} else {
		list, readErr := r.output("xcrun", "devicectl", "list", "devices")
		if readErr != nil {
			return readErr
		}
		id := ""
		pattern := regexp.MustCompile(`^[0-9A-F]{8}-[0-9A-F]{16}$`)
		for _, line := range strings.Split(list, "\n") {
			if strings.HasPrefix(line, r.device+" ") {
				for _, field := range strings.Fields(line) {
					if pattern.MatchString(field) {
						id = field
					}
				}
			}
		}
		if id == "" {
			return fmt.Errorf("promo-record: 端末が見つからない: %s", r.device)
		}
		err = r.physical(args[1], args[2], id)
	}
	if err != nil {
		return err
	}
	fmt.Printf("素材: %s（シナリオの記録は%s）\n", args[2], r.log)
	return nil
}
func Screenshots(args []string) error {
	if len(args) != 1 {
		return fmt.Errorf("readme-screenshots: 使い方: Tools/run readme-screenshots '<シミュレーターの名前>'")
	}
	ctx, cleanup := signalContext()
	defer cleanup()
	work, err := os.MkdirTemp("", "scia-screenshots-")
	if err != nil {
		return err
	}
	r := runner{ctx, args[0], filepath.Join(work, "test.log")}
	destination, err := sim.Destination(r.device)
	if err != nil {
		return err
	}
	if err := r.command(true, "xcrun", "simctl", "bootstatus", r.device, "-b"); err != nil {
		return err
	}
	if err := r.build(destination); err != nil {
		return err
	}
	if err := r.command(false, "swift", "Tools/sim-keyboard.swift", r.device, "hardware"); err != nil {
		return err
	}
	restore, err := r.appearance()
	if err != nil {
		return err
	}
	defer restore()
	result := filepath.Join(work, "result.xcresult")
	if err := r.test(destination, "SciaUITests/ReadmeScreenshotsUITests/testReadmeScreenshots", "-resultBundlePath", result); err != nil {
		return err
	}
	attachments := filepath.Join(work, "attachments")
	if err := r.command(true, "xcrun", "xcresulttool", "export", "attachments", "--path", result, "--output-path", attachments); err != nil {
		return err
	}
	data, err := os.ReadFile(filepath.Join(attachments, "manifest.json"))
	if err != nil {
		return err
	}
	var manifest []struct {
		Attachments []struct{ SuggestedHumanReadableName, ExportedFileName string }
	}
	if err := json.Unmarshal(data, &manifest); err != nil {
		return err
	}
	count := 0
	for _, test := range manifest {
		for _, a := range test.Attachments {
			name := strings.SplitN(a.SuggestedHumanReadableName, "_", 2)[0]
			out := filepath.Join("docs/images", name+".webp")
			if err := r.command(false, "cwebp", "-quiet", "-q", "85", "-m", "6", filepath.Join(attachments, a.ExportedFileName), "-o", out); err != nil {
				return err
			}
			fmt.Println(out)
			count++
		}
	}
	if count == 0 {
		return fmt.Errorf("readme-screenshots: 結果のバンドルにスクリーンショットがない。%s", filepath.Join(attachments, "manifest.json"))
	}
	return nil
}
