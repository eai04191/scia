package remoteworker

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
)

// workCopy は、送られてきた中身を置いて走らせる場所。枠のロックを持っている間だけ触る。
type workCopy struct {
	ctx  context.Context
	root string
	// 前に受け取った中身が残っているので、次は違いだけを受け取れる。
	gitDir string
	// 中身を信用しない。前の回のコマンドが残したシンボリックリンクなどから、作業コピーの外を読み書きしないよう、gitもsandboxの中で走らせる。
	untrusted bool
}

func (c workCopy) git(args ...string) *exec.Cmd {
	words := append([]string{"git", "--git-dir=" + c.gitDir, "--work-tree=" + c.root}, args...)
	if c.untrusted {
		words = confine(c.root, c.gitDir, c.gitDir, []string{"GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=" + os.DevNull}, words)
	}
	cmd := exec.Command(words[0], words[1:]...)
	cmd.Dir = c.root
	return cmd
}
func (c workCopy) run(args ...string) (string, error) {
	cmd := c.git(args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout, cmd.Stderr = &stdout, &stderr
	if err := tool.WaitContext(c.ctx, cmd); err != nil {
		return "", fmt.Errorf("git %s: %w: %s", args[0], err, strings.TrimSpace(stderr.String()))
	}
	return strings.TrimSpace(stdout.String()), nil
}

func (c workCopy) broken() string { return c.root + ".broken" }

// open は、使える状態の作業コピーを用意する。前の回で壊れていれば作り直す。ignoredは、送られてきた中身に入れない.gitignoreの書き方。
func (c workCopy) open(ignored []string) error {
	if exists(c.broken()) {
		if err := os.RemoveAll(c.root); err != nil {
			return err
		}
		if err := os.RemoveAll(c.gitDir); err != nil {
			return err
		}
		if err := os.Remove(c.broken()); err != nil {
			return err
		}
	}
	if err := os.MkdirAll(c.root, 0755); err != nil {
		return err
	}
	if err := c.removeIncluded(); err != nil {
		return err
	}
	// 作業コピーを触るのはロックを持っている回だけなので、残っているロックは、途中で落ちた回のもの。
	if err := os.Remove(filepath.Join(c.gitDir, "index.lock")); err != nil && !os.IsNotExist(err) {
		return err
	}
	if !exists(filepath.Join(c.gitDir, "HEAD")) {
		if err := os.MkdirAll(c.gitDir, 0755); err != nil {
			return err
		}
		if _, err := c.run("init", "-q", "-b", "job"); err != nil {
			return err
		}
	}
	return os.WriteFile(filepath.Join(c.gitDir, "info/exclude"), []byte(strings.Join(ignored, "\n")+"\n"), 0644)
}

// trees は、そろっていると分かっている中身を、新しい順に返す。
func (c workCopy) trees() []string {
	out, err := c.run("log", "--format=%T", "-n", "20")
	if err != nil {
		return nil
	}
	return strings.Fields(out)
}

// receive は、treeの中身のうち、まだないものを受け取る。
func (c workCopy) receive(tree string, have []string, conn *remotejob.Conn, frames <-chan []byte) error {
	if err := conn.SendJSON(remotejob.KindEvent, remotejob.Event{Name: remotejob.EventNeed, Trees: have}); err != nil {
		return err
	}
	stream := remotejob.NewStream(c.ctx, frames)
	defer stream.Close()
	first := make([]byte, 1)
	if _, err := io.ReadFull(stream, first); err != nil {
		if c.ctx.Err() != nil {
			return context.Cause(c.ctx)
		}
		return nil
	}
	cmd := c.git("index-pack", "--stdin", "--fix-thin")
	cmd.Stdin = io.MultiReader(bytes.NewReader(first), stream)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := tool.WaitContext(c.ctx, cmd); err != nil {
		return fmt.Errorf("git index-pack: %w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

// checkout は、作業コピーをtreeの中身にする。中身の同じファイルは書き直さず、更新日時を保つ。差分ビルドに使うため。
func (c workCopy) checkout(tree string) error {
	// 前の回のコマンドや、mainを取り込んでいないbranchの入口が送ったworkerが、ファイルを書き換えていることがある。先に今のファイルをindexに合わせる。
	if _, err := c.run("add", "-A"); err != nil {
		return err
	}
	if _, err := c.run("read-tree", "--reset", "-u", tree); err != nil {
		return err
	}
	if _, err := c.run("clean", "-ffdq"); err != nil {
		return err
	}
	got, err := c.current()
	if err != nil {
		return err
	}
	if got != tree {
		return fmt.Errorf("受け取った中身のtreeが違います: %s != %s", got, tree)
	}
	_, err = c.run("-c", "user.name=runner", "-c", "user.email=runner@localhost", "commit", "-q", "--allow-empty", "-m", "job "+tree)
	return err
}

// current は、今のファイルのtreeを返す。
func (c workCopy) current() (string, error) {
	if _, err := c.run("add", "-A"); err != nil {
		return "", err
	}
	return c.run("write-tree")
}

func (c workCopy) sync(tree string, conn *remotejob.Conn, frames <-chan []byte) error {
	have := c.trees()
	err := c.receive(tree, have, conn, frames)
	if err == nil {
		err = c.checkout(tree)
	}
	if err == nil || len(have) == 0 || c.ctx.Err() != nil {
		return err
	}
	// 基準にした中身が欠けていると、違いだけを受け取っても元に戻せない。全部を受け取り直す。
	if err := c.receive(tree, nil, conn, frames); err != nil {
		return err
	}
	return c.checkout(tree)
}
