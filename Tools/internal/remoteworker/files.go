package remoteworker

import (
	"encoding/json"
	"os"
	"path/filepath"
	"scia.tools/internal/remotejob"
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
	return remotejob.Receive(w.ctx, stream, w.copy.root, w.copy.root+".incoming", paths)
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
	paths := w.request.Output
	if w.request.ReusesBuild {
		for _, dir := range []string{".", "Packages/*", "Tools/*"} {
			for _, pattern := range builtTests {
				found, err := filepath.Glob(filepath.Join(w.copy.root, dir, pattern))
				if err != nil {
					return err
				}
				for _, path := range found {
					if err := os.RemoveAll(path); err != nil {
						return err
					}
				}
			}
		}
	}
	for _, path := range paths {
		if err := os.RemoveAll(filepath.Join(w.copy.root, path)); err != nil {
			return err
		}
	}
	return nil
}

// sendOutput は、頼まれたもののうち、コマンドが作ったものを返す。落ちた回でも、結果のファイルなどを読めるように返す。
func (w *worker) sendOutput() error {
	var made []string
	for _, path := range w.request.Output {
		if exists(filepath.Join(w.copy.root, path)) {
			made = append(made, path)
		}
	}
	if len(made) == 0 {
		return nil
	}
	if err := w.event(remotejob.Event{Name: remotejob.EventOutput, Output: made}); err != nil {
		return err
	}
	if err := remotejob.Archive(w.ctx, w.conn.Writer(remotejob.KindFiles), w.copy.root, made); err != nil {
		return err
	}
	return w.conn.Send(remotejob.KindFiles, nil)
}
