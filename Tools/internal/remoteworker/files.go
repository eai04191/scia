package remoteworker

import (
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/simcache"
	"slices"
	"strings"
)

func (c workCopy) included() string { return c.root + ".included" }

// placeIncluded は、.gitignoreの対象を受け取って、作業コピーに置く。途中で落ちても次の依頼に残さないよう、置くパスを先に記録する。
func (w *worker) placeIncluded() error {
	paths := w.request.Include
	if len(paths) == 0 {
		return nil
	}
	data, err := json.Marshal(paths)
	if err != nil {
		return err
	}
	if err := os.WriteFile(w.copy.included(), data, 0600); err != nil {
		return err
	}
	if err := w.event(remotejob.Event{Name: remotejob.EventInclude}); err != nil {
		return err
	}
	stream := remotejob.NewStream(w.ctx, w.frames)
	defer stream.Close()
	incoming := w.copy.root + ".incoming"
	defer os.RemoveAll(incoming)
	if err := remotejob.Extract(w.ctx, stream, incoming); err != nil {
		return err
	}
	return remotejob.Place(incoming, w.copy.root, paths)
}

// removeIncluded は、placeIncludedで置いたものを消す。
func (c workCopy) removeIncluded() error {
	data, err := os.ReadFile(c.included())
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	var paths []string
	if err := json.Unmarshal(data, &paths); err != nil {
		return err
	}
	for _, path := range append(paths, "../"+filepath.Base(c.root)+".incoming") {
		if err := os.RemoveAll(filepath.Join(c.root, path)); err != nil {
			return err
		}
	}
	return os.Remove(c.included())
}

// テストを走らせるだけのコマンドが使う、ビルド済みのテスト
var builtTests = []string{".build/out/Products/*/*.xctest", ".build/*/*/*.xctest", "DerivedData/Build/Products/*.xctestrun"}

// forgetOutputs は、前の依頼が作ったものを、この依頼の結果として返さないように消す。
func (w *worker) forgetOutputs() error {
	patterns := slices.Clone(w.request.Output)
	if w.request.TestApp != "" {
		patterns = append(patterns, remotejob.TestFiles)
	}
	if w.request.ReusesBuild {
		for _, dir := range []string{".", "Packages/*", "Tools/*"} {
			for _, pattern := range builtTests {
				patterns = append(patterns, filepath.Join(dir, pattern))
			}
		}
	}
	if len(w.request.Products) > 0 && !w.request.Tests {
		// テストのビルドは、テストをアプリの中に入れる。アプリだけのビルドは、残っていれば入れたまま署名する。
		for _, app := range append(slices.Clone(w.request.Products), "DerivedData/Build/Products/*/*.app") {
			patterns = append(patterns, filepath.Join(app, "PlugIns/*.xctest"))
		}
	}
	paths, err := remotejob.Expand(w.copy.root, patterns)
	if err != nil {
		return err
	}
	for _, path := range paths {
		if err := os.RemoveAll(filepath.Join(w.copy.root, path)); err != nil {
			return err
		}
	}
	return remotejob.ForgetBundles(w.copy.root, w.request.Products)
}

// sendOutput は、頼まれたもののうち、コマンドが作ったものを返す。落ちた回でも、結果のファイルなどを読めるように返す。
func (w *worker) sendOutput() error {
	made, err := remotejob.Expand(w.copy.root, w.request.Output)
	if err != nil {
		return err
	}
	if w.request.TestApp != "" {
		found, err := w.collectTestFiles()
		if err != nil {
			return err
		}
		if found {
			made = append(made, remotejob.TestFiles)
		}
	}
	return w.send(remotejob.EventOutput, made)
}

// sendProducts は、頼まれたビルドの結果を返す。
func (w *worker) sendProducts() error {
	found, err := remotejob.Products(w.copy.root, w.request.Products)
	if err != nil {
		return err
	}
	w.products = found
	return w.send(remotejob.EventProducts, found)
}
func (w *worker) send(name remotejob.EventName, paths []string) error {
	if len(paths) == 0 {
		return nil
	}
	if err := w.event(remotejob.Event{Name: name, Output: paths}); err != nil {
		return err
	}
	if err := remotejob.Archive(w.ctx, w.conn.Writer(remotejob.KindFiles), w.copy.root, paths); err != nil {
		return err
	}
	return w.conn.Send(remotejob.KindFiles, nil)
}

// collectTestFiles は、この回のテストがアプリの一時フォルダーに書いたファイルを、作業コピーに集める。集めたものがあったかを返す。
func (w *worker) collectTestFiles() (bool, error) {
	data, err := simcache.Simctl{Ctx: w.ctx}.Data(w.slot.sim, w.request.TestApp)
	var failed *exec.ExitError
	if errors.As(err, &failed) {
		// テストを始める前に落ちた回では、アプリが入っていない。
		return false, nil
	}
	if err != nil {
		return false, err
	}
	temporary := filepath.Join(data, "tmp")
	found := false
	err = filepath.WalkDir(temporary, func(path string, e fs.DirEntry, err error) error {
		if err == nil && e.IsDir() && strings.HasPrefix(e.Name(), "TestScratch-") {
			// テストが自分で片付ける、使い捨てのフォルダー（SciaTestingのScratch）
			return filepath.SkipDir
		}
		if err != nil || !e.Type().IsRegular() {
			return err
		}
		info, err := e.Info()
		if err != nil || info.ModTime().Before(w.started) {
			return err
		}
		relative, err := filepath.Rel(temporary, path)
		if err != nil {
			return err
		}
		target := filepath.Join(w.copy.root, remotejob.TestFiles, relative)
		if err := os.MkdirAll(filepath.Dir(target), 0755); err != nil {
			return err
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		found = true
		return os.WriteFile(target, data, 0644)
	})
	if os.IsNotExist(err) {
		err = nil
	}
	return found, err
}
