package sim

import (
	"bytes"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"image"
	_ "image/png"
	"io"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"time"
)

func plistXML(path string) ([]byte, error) {
	return tool.Output("plutil", "-convert", "xml1", "-o", "-", path)
}
func rootKeys(data []byte) ([]string, error) {
	decoder := xml.NewDecoder(bytes.NewReader(data))
	depth := 0
	var keys []string
	for {
		tok, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, err
		}
		switch t := tok.(type) {
		case xml.StartElement:
			depth++
			if t.Name.Local == "key" && depth == 3 {
				var key string
				if err = decoder.DecodeElement(&key, &t); err != nil {
					return nil, err
				}
				keys = append(keys, key)
				depth--
			}
		case xml.EndElement:
			depth--
		}
	}
	return keys, nil
}
func screenScale(sim string) (int, error) {
	d, err := findDevice(sim)
	if err != nil {
		return 0, err
	}
	data, err := tool.Output("xcrun", "simctl", "list", "devicetypes", "-j")
	if err != nil {
		return 0, err
	}
	var types struct {
		DeviceTypes []struct{ Identifier, BundlePath string }
	}
	if err = json.Unmarshal(data, &types); err != nil {
		return 0, err
	}
	bundle := ""
	for _, t := range types.DeviceTypes {
		if t.Identifier == d.DeviceTypeIdentifier {
			bundle = t.BundlePath
			break
		}
	}
	if bundle == "" {
		return 0, fail("端末の種類が見つからない: %s", d.DeviceTypeIdentifier)
	}
	data, err = plistXML(filepath.Join(bundle, "Contents/Resources/capabilities.plist"))
	if err != nil {
		return 0, err
	}
	decoder := xml.NewDecoder(bytes.NewReader(data))
	found := false
	for {
		tok, err := decoder.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return 0, err
		}
		if start, ok := tok.(xml.StartElement); ok {
			if start.Name.Local == "key" {
				var key string
				if err = decoder.DecodeElement(&key, &start); err != nil {
					return 0, err
				}
				found = key == "ArtworkDeviceScaleFactor"
			} else if found {
				var value string
				if err = decoder.DecodeElement(&value, &start); err != nil {
					return 0, err
				}
				factor, err := strconv.ParseFloat(value, 64)
				if err != nil {
					return 0, err
				}
				if factor < 1 || factor > 16 {
					return 0, fmt.Errorf("invalid ArtworkDeviceScaleFactor: %v", factor)
				}
				return int(factor), nil
			}
		}
	}
	return 0, fmt.Errorf("ArtworkDeviceScaleFactorがない")
}
func capture(sim, path, display string) error {
	if err := exec.Command("xcrun", "simctl", "io", sim, "screenshot", "--display="+display, "--type=png", path).Run(); err != nil {
		return fail("撮影できない: %s（画面: %s）", sim, display)
	}
	return nil
}
func inspect(path string, side bool) (string, bool, error) {
	small := path + ".small.bmp"
	if err := exec.Command("sips", "-Z", "96", "-s", "format", "bmp", path, "--out", small).Run(); err != nil {
		return "", false, err
	}
	data, err := os.ReadFile(small)
	if err != nil {
		return "", false, err
	}
	return InspectBMP(data, side)
}
func (r runner) settle(sim, path, display string) (string, error) {
	d, err := findDevice(sim)
	if err != nil {
		return "", err
	}
	side := d.DeviceTypeIdentifier == "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"
	timeout, err := envSeconds("SETTLE_TIMEOUT", 6)
	if err != nil {
		return "", err
	}
	start := r.now().Unix()
	previous := ""
	for {
		if err := r.ctx.Err(); err != nil {
			return "", err
		}
		if err = capture(sim, path, display); err != nil {
			return "", err
		}
		hash, blank, err := inspect(path, side)
		if err != nil {
			return "", fail("撮ったコマを調べられない: %s: %v", path, err)
		}
		if hash == previous && !blank {
			return "止まった", nil
		}
		if r.now().Unix()-start >= timeout {
			state := "止まっていない"
			if blank {
				state = "何も描かれていない"
			}
			return fmt.Sprintf("%s（%d秒で諦めた）", state, timeout), nil
		}
		previous = hash
	}
}
func (r runner) shot(args []string) error {
	if len(args) < 1 {
		return fail("端末が必要")
	}
	sim := args[0]
	if err := r.requireLease(sim); err != nil {
		return err
	}
	args = args[1:]
	options := map[string]string{}
	settle := true
	for len(args) > 0 {
		if args[0] == "--no-settle" {
			settle = false
			args = args[1:]
			continue
		}
		if len(args) < 2 {
			return fail("%sに値が必要", args[0])
		}
		switch args[0] {
		case "--width", "--crop", "--out", "--full", "--display":
			options[args[0]] = args[1]
		default:
			return fail("知らない引数: %s（保存先は--out、原寸の保存先は--fullで指定する）", args[0])
		}
		args = args[2:]
	}
	display := options["--display"]
	if display == "" {
		display = "primary"
	}
	root := filepath.Join(os.TempDir(), "scia-sim")
	if err := os.MkdirAll(root, 0755); err != nil {
		return err
	}
	dir, err := os.MkdirTemp(root, r.now().Format("150405")+".")
	if err != nil {
		return err
	}
	raw := filepath.Join(dir, "raw.png")
	start := r.now()
	stable := "待っていない"
	if settle {
		stable, err = r.settle(sim, raw, display)
	} else {
		err = capture(sim, raw, display)
	}
	if err != nil {
		return err
	}
	data, err := os.ReadFile(raw)
	if err != nil {
		return err
	}
	if full := options["--full"]; full != "" {
		if err = os.WriteFile(full, data, 0644); err != nil {
			return err
		}
	}
	scale, err := screenScale(sim)
	if err != nil {
		return err
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(data))
	if err != nil {
		return err
	}
	pointWidth := config.Width / scale
	source := raw
	origin := "0,0"
	if crop := options["--crop"]; crop != "" {
		parts := strings.Split(crop, ",")
		if len(parts) != 4 {
			return fail("cropはx,y,w,hで指定する")
		}
		v := make([]int, 4)
		for i, p := range parts {
			v[i], err = strconv.Atoi(p)
			if err != nil {
				return err
			}
		}
		source = filepath.Join(dir, "crop.png")
		cmd := exec.Command("sips", "-c", strconv.Itoa(v[3]*scale), strconv.Itoa(v[2]*scale), "--cropOffset", strconv.Itoa(v[1]*scale), strconv.Itoa(v[0]*scale), raw, "--out", source)
		cmd.Stderr = os.Stderr
		if err = tool.WaitContext(r.ctx, cmd); err != nil {
			return err
		}
		pointWidth = v[2]
		origin = parts[0] + "," + parts[1]
	}
	width := pointWidth
	if w := options["--width"]; w != "" {
		width, err = strconv.Atoi(w)
		if err != nil {
			return err
		}
	}
	if width <= 0 {
		return fail("幅は正の整数にする")
	}
	out := options["--out"]
	if out == "" {
		out = filepath.Join(dir, "shot.jpg")
	}
	cmd := exec.Command("sips", "-s", "format", "jpeg", "-s", "formatOptions", "70", "--resampleWidth", strconv.Itoa(width), source, "--out", out)
	cmd.Stderr = os.Stderr
	if err = tool.WaitContext(r.ctx, cmd); err != nil {
		return err
	}
	ratio := strconv.FormatFloat(math.RoundToEven(float64(pointWidth)/float64(width)*1000)/1000, 'f', -1, 64)
	if !strings.Contains(ratio, ".") {
		ratio += ".0"
	}
	fmt.Printf("%s\n画面: %s（%.1f秒） 画像: %dpx幅 画像の1px = %spt 左上 = (%s)pt\n", out, stable, r.now().Sub(start).Seconds(), width, ratio, origin)
	if full := options["--full"]; full != "" {
		fmt.Println("原寸: " + full)
	}
	return nil
}
func (r runner) dump(sim string) error {
	if err := r.requireLease(sim); err != nil {
		return err
	}
	enabled, _ := quiet("xcrun", "simctl", "spawn", sim, "defaults", "read", "com.apple.Accessibility", "ApplicationAccessibilityEnabled")
	if enabled != "1" {
		if err := r.run("xcrun", "simctl", "spawn", sim, "defaults", "write", "com.apple.Accessibility", "ApplicationAccessibilityEnabled", "-bool", "true"); err != nil {
			return err
		}
		return fail("アクセシビリティの要素を作る設定を入れた。アプリを起動し直してからもう一度dumpする")
	}
	container, err := quiet("xcrun", "simctl", "get_app_container", sim, bundleID, "data")
	if err != nil {
		return fail("アプリが入っていない: %s", sim)
	}
	file := filepath.Join(container, "Documents/AgentDump/screen.txt")
	if err = remove(file); err != nil {
		return err
	}
	if err = r.run("xcrun", "simctl", "openurl", sim, "scia-debug://dump"); err != nil {
		return err
	}
	deadline := r.now().Unix() + 8
	for {
		data, err := os.ReadFile(file)
		if err == nil {
			_, err = os.Stdout.Write(data)
			return err
		}
		if !os.IsNotExist(err) {
			return err
		}
		if r.now().Unix() >= deadline {
			return fail("書き出されない。アプリが起動していないか、デバッグビルドでない")
		}
		if err = r.sleep(100 * time.Millisecond); err != nil {
			return err
		}
	}
}
func remove(path string) error {
	err := os.Remove(path)
	if os.IsNotExist(err) {
		return nil
	}
	return err
}
func (r runner) open(sim, url string) error {
	if err := r.requireLease(sim); err != nil {
		return err
	}
	list, err := quiet("xcrun", "simctl", "spawn", sim, "launchctl", "list")
	if err != nil || !strings.Contains(list, "UIKitApplication:"+bundleID+"[") {
		if _, err = quiet("xcrun", "simctl", "launch", sim, bundleID); err != nil {
			return fail("アプリを起動できない: %s", sim)
		}
		container, err := quiet("xcrun", "simctl", "get_app_container", sim, bundleID, "data")
		if err != nil {
			return fail("アプリが入っていない: %s", sim)
		}
		file := filepath.Join(container, "Documents/AgentDump/screen.txt")
		if err = remove(file); err != nil {
			return err
		}
		timeout, err := envSeconds("OPEN_TIMEOUT", 30)
		if err != nil {
			return err
		}
		deadline, resend := r.now().Unix()+timeout, int64(0)
		for {
			if _, err = os.Stat(file); err == nil {
				break
			}
			if !os.IsNotExist(err) {
				return err
			}
			if r.now().Unix() >= deadline {
				return fail("起動したアプリが%d秒たっても応えない。デバッグビルドでないか、起動で止まっている", timeout)
			}
			if r.now().Unix() >= resend {
				if err = r.run("xcrun", "simctl", "openurl", sim, "scia-debug://dump"); err != nil {
					return fail("scia-debug://を受け付けない。デバッグビルドを入れる")
				}
				resend = r.now().Unix() + 3
			}
			if err = r.sleep(100 * time.Millisecond); err != nil {
				return err
			}
		}
	}
	return r.run("xcrun", "simctl", "openurl", sim, url)
}
func (r runner) reset(sim string) error {
	if err := r.requireLease(sim); err != nil {
		return err
	}
	container, err := quiet("xcrun", "simctl", "get_app_container", sim, bundleID, "data")
	if err != nil {
		return fail("アプリが入っていない: %s", sim)
	}
	_, _ = quiet("xcrun", "simctl", "terminate", sim, bundleID)
	domain := filepath.Join(container, "Library/Preferences", bundleID)
	if _, err = os.Stat(domain + ".plist"); os.IsNotExist(err) {
		fmt.Println("設定はまだない: " + sim)
		return nil
	} else if err != nil {
		return err
	}
	data, err := plistXML(domain + ".plist")
	if err != nil {
		return err
	}
	keys, err := rootKeys(data)
	if err != nil {
		return err
	}
	count := 0
	for _, key := range keys {
		for _, prefix := range []string{"settings.", "tuning.", "tuningPanel.", "debug."} {
			if strings.HasPrefix(key, prefix) {
				if err = r.run("xcrun", "simctl", "spawn", sim, "defaults", "delete", domain, key); err != nil {
					return err
				}
				count++
				break
			}
		}
	}
	fmt.Printf("設定を既定に戻した（%d個）: %s\n", count, sim)
	return r.selectSharedAccount(sim, container, domain, data)
}

// ローカルのサーバーのアカウント（`add-local-account`で足したもの）を開いたまま返された端末でも、次の借り手がstellaria.networkで使えるようにする。
// ウインドウはそれぞれ開いていたアカウントを`UISceneSession.userInfo`に持ち、`accounts.current`より先に使うので、ほかのアカウントを開いていたウインドウの保存も消す。
func (r runner) selectSharedAccount(sim, container, domain string, data []byte) error {
	current, order, err := accountSelection(data)
	if err != nil {
		return err
	}
	shared := sharedAccount(order)
	if shared == "" {
		return nil
	}
	if current != shared {
		if err = r.run("xcrun", "simctl", "spawn", sim, "defaults", "write", domain, currentAccountKey, "-string", shared); err != nil {
			return err
		}
		fmt.Printf("選んでいるアカウントを%sに戻した（%s から）: %s\n", sharedAccountServer, current, sim)
	}
	savedState := filepath.Join(container, "Library/Saved Application State", bundleID+".savedState")
	others, err := windowAccountsOtherThan(savedState, shared)
	if err != nil || len(others) == 0 {
		return err
	}
	if err = os.RemoveAll(savedState); err != nil {
		return err
	}
	fmt.Printf("ほかのアカウント（%s）を開いていたウインドウの保存を消した: %s\n", strings.Join(others, "、"), sim)
	return nil
}
