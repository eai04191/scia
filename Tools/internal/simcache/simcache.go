// Package simcache は、シミュレーターの端末の中にiOSが溜め、テストや操作を重ねると膨らみ続けるキャッシュを片付ける。
package simcache

import (
	"context"
	"fmt"
	"io"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/simdevices"
	"scia.tools/internal/tool"
	"strings"
	"syscall"
	"time"
)

// 端末のdataからの相対パス。フォルダーの中身を消してフォルダーは残す。
// simctl eraseは使わない。docs/test-dispatch.mdの「別のMacの準備」で作ったキーチェーンや、ログインなどの状態も消えるため。
var Paths = []string{
	"Library/Caches/com.apple.coresymbolicationd",
	"Library/Application Support/com.apple.PosterKit/temp",
	"Library/Application Support/PRBPosterExtensionDataStore",
	"var/db/diagnostics",
}

const Limit = 4 << 30

type Control interface {
	Lookup(name string) (simdevices.Device, error)
	Shutdown(name string) error
}

type Simctl struct{ Ctx context.Context }

func (s Simctl) Lookup(name string) (simdevices.Device, error) {
	data, err := s.output("list", "devices", "-j")
	if err != nil {
		return simdevices.Device{}, err
	}
	devices, err := simdevices.Read(data)
	if err != nil {
		return simdevices.Device{}, err
	}
	for _, d := range devices {
		if d.Name == name {
			return d, nil
		}
	}
	return simdevices.Device{}, fmt.Errorf("端末が見つかりません: %s", name)
}

// Data は、端末に入っているアプリのデータの場所を返す。
func (s Simctl) Data(name, app string) (string, error) {
	data, err := s.output("get_app_container", name, app, "data")
	return strings.TrimSpace(string(data)), err
}

// output は、simctlを走らせて出力を返す。CoreSimulatorが応答しないと、simctlは終わらない。
func (s Simctl) output(args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(s.Ctx, 30*time.Second)
	defer cancel()
	data, err := exec.CommandContext(ctx, "xcrun", append([]string{"simctl"}, args...)...).Output()
	if ctx.Err() != nil {
		return nil, fmt.Errorf("simctl %sが終わりません: %w", args[0], context.Cause(ctx))
	}
	return data, err
}
func (s Simctl) Shutdown(name string) error {
	ctx, cancel := context.WithTimeout(s.Ctx, 40*time.Second)
	defer cancel()
	cmd := exec.Command("xcrun", "simctl", "shutdown", name)
	cmd.Stderr = os.Stderr
	return tool.WaitContext(ctx, cmd)
}

// DiskUsage はduと同じく、ファイルが実際に使っているブロックで数える。pathがなければ0。
func DiskUsage(path string) (int64, error) {
	var total int64
	err := filepath.WalkDir(path, func(_ string, e fs.DirEntry, err error) error {
		if os.IsNotExist(err) {
			return nil
		}
		if err != nil {
			return err
		}
		// 起動中の端末を測るので、一覧を読んだあとに消えたファイルは数えない。
		info, err := e.Info()
		if os.IsNotExist(err) {
			return nil
		}
		if err != nil {
			return err
		}
		total += info.Sys().(*syscall.Stat_t).Blocks * 512
		return nil
	})
	return total, err
}

// Clean はPathsの合計がlimit以上なら、端末を終了してから中身を消す。起動中に消してよいかは確かめていないため。
// 起動し直すのは呼び出し側。ほかの処理が端末を使わないよう、貸し出しのロックを持ったまま呼ぶ。
func Clean(out io.Writer, c Control, name string, limit int64) error {
	d, err := c.Lookup(name)
	if err != nil {
		return err
	}
	var size int64
	for _, rel := range Paths {
		n, err := DiskUsage(filepath.Join(d.DataPath, rel))
		if err != nil {
			return err
		}
		size += n
	}
	if size < limit {
		return nil
	}
	fmt.Fprintf(out, "%s のキャッシュが%dMBあるので、終了して消します\n", name, size>>20)
	if d.State != "Shutdown" {
		if err := c.Shutdown(name); err != nil {
			return fmt.Errorf("キャッシュを消すために %s を終了できません: %w", name, err)
		}
		if d, err = c.Lookup(name); err != nil {
			return err
		}
		if d.State != "Shutdown" {
			return fmt.Errorf("キャッシュを消すために %s を終了しましたが、状態が %s のままです", name, d.State)
		}
	}
	for _, rel := range Paths {
		dir := filepath.Join(d.DataPath, rel)
		entries, err := os.ReadDir(dir)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return err
		}
		for _, e := range entries {
			if err := os.RemoveAll(filepath.Join(dir, e.Name())); err != nil {
				return err
			}
		}
	}
	return nil
}
