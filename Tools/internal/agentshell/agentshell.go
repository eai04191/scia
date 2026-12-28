// Package agentshell は、agentのシェルで打たれたビルドとテストを別のMacへ回すためのコマンドを、Sciaの共有の.gitに用意する。
package agentshell

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/testdispatch"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

// shell は、共有の.gitの中の、用意したものを置くフォルダー。
type shell struct{ home string }

// Home は、用意したものを置くフォルダーを返す。別のMacの設定がなければ、どのビルドも今いるMacで走らせるので、空を返す。
func Home() (string, error) { return HomeOf(tool.Root()) }

// HomeOf は、rootのリポジトリのHomeを返す。
func HomeOf(root string) (string, error) {
	data, err := exec.Command("git", "-C", root, "rev-parse", "--path-format=absolute", "--git-common-dir").Output()
	if err != nil {
		return "", err
	}
	shared := strings.TrimSpace(string(data))
	if _, err := os.Stat(filepath.Join(shared, testdispatch.ConfigName)); os.IsNotExist(err) {
		return "", nil
	} else if err != nil {
		return "", err
	}
	return filepath.Join(shared, agentshim.HomeName), nil
}

// Entry は、homeに置いた入口のパスを返す。
func Entry(home string) string { return filepath.Join(home, agentshim.EntryName) }

const (
	// 用意したもののもとになった、Toolsのtree
	versionName = "source"
	// PATHの先頭に差し替えるコマンドを置いたsessionの記録を置くフォルダー
	sessionsName = "sessions"
	// homeに置くものを用意させる引数
	installCommand = "install"
)

// Prepare は、homeに、差し替えるコマンドと入口を用意する。もとのソースが前と同じなら何もしない。
func Prepare(ctx context.Context, home string) error {
	tree, err := source()
	if err != nil {
		return err
	}
	current := func() bool {
		data, err := os.ReadFile(filepath.Join(home, versionName))
		return err == nil && strings.TrimSpace(string(data)) == tree
	}
	if current() {
		return nil
	}
	if err := os.MkdirAll(filepath.Join(home, sessionsName), 0755); err != nil {
		return err
	}
	lock, err := tool.Lock(ctx, filepath.Join(home, ".lock"), -1)
	if err != nil {
		return err
	}
	defer lock.Close()
	if current() {
		return nil
	}
	forgetSessions(filepath.Join(home, sessionsName))
	incoming, err := os.MkdirTemp(home, ".incoming-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	tools := filepath.Join(incoming, "Tools")
	if err := extract(ctx, tree, tools); err != nil {
		return err
	}
	// 何を置くかは、取り出したToolsに決めさせる。このコードで決めると、mainを取り込んでいない作業ツリーで始まったsessionが、mainで増えたものを置かないまま、mainのものを置いたと記録する。
	cmd := exec.Command("go", "-C", tools, "run", "-buildvcs=false", "-trimpath", "./cmd/agent-shell", installCommand, tools, home)
	cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(home, versionName), []byte(tree+"\n"), 0644)
}

// install は、toolsにあるToolsのソースから、homeに置くものを作る。
func install(ctx context.Context, tools, home string) error {
	incoming, err := os.MkdirTemp(home, ".incoming-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	if err := agentshim.Build(ctx, tools, agentshim.EntryName, filepath.Join(incoming, agentshim.EntryName), "CGO_ENABLED=0"); err != nil {
		return err
	}
	if err := testdispatch.BuildWorker(ctx, tools, filepath.Join(incoming, testdispatch.WorkerName)); err != nil {
		return err
	}
	for _, name := range []string{testdispatch.WorkerName, agentshim.EntryName} {
		if err := os.Rename(filepath.Join(incoming, name), filepath.Join(home, name)); err != nil {
			return err
		}
	}
	return agentshim.Install(ctx, tools, filepath.Join(home, agentshim.CommandsName), agentshim.ShellCommands)
}

// source は、用意するもののもとにするToolsのtreeを返す。branchごとに違うものを入れ合わないよう、mainのものを使う。mainにまだなければ、今の作業ツリーのものを使う。
func source() (string, error) {
	git := func(args ...string) *exec.Cmd {
		return exec.Command("git", append([]string{"-C", tool.Root()}, args...)...)
	}
	tree := "main"
	if git("cat-file", "-e", "main:Tools/cmd/agent-shell/main.go").Run() != nil {
		var err error
		if tree, err = checkstamp.TreeOf(git, ""); err != nil {
			return "", err
		}
	}
	data, err := git("rev-parse", tree+":Tools").Output()
	return strings.TrimSpace(string(data)), err
}

// extract は、treeの中身をdirに書き出す。
func extract(ctx context.Context, tree, dir string) error {
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	archive := exec.Command("git", "-C", tool.Root(), "archive", "--format=tar", tree)
	var data, stderr bytes.Buffer
	archive.Stdout, archive.Stderr = &data, &stderr
	if err := tool.WaitContext(ctx, archive); err != nil {
		return fmt.Errorf("git archive: %w: %s", err, stderr.String())
	}
	unpack := exec.Command("tar", "-x", "-C", dir)
	unpack.Stdin, unpack.Stderr = &data, os.Stderr
	return tool.WaitContext(ctx, unpack)
}

var validSession = regexp.MustCompile(`^[A-Za-z0-9_-]+$`)

// Shimmed は、sessionのシェルのPATHの先頭に、差し替えるコマンドを置いたかを返す。
func Shimmed(home, session string) bool {
	if !validSession.MatchString(session) {
		return false
	}
	_, err := os.Stat(filepath.Join(home, sessionsName, session))
	return err == nil
}

// forgetSessions は、1か月始まり直していないsessionの記録を消す。まだ動いていても、hookが文面を見て止めるようになるだけで、ビルドは走らない。
func forgetSessions(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		if info, err := e.Info(); err == nil && time.Since(info.ModTime()) > 30*24*time.Hour {
			_ = os.Remove(filepath.Join(dir, e.Name()))
		}
	}
}

// Run は、Claude CodeのSessionStartのhookから呼ばれ、sessionのシェルのPATHの先頭に、差し替えるコマンドを置く。
func Run(args []string) error {
	if len(args) == 3 && args[0] == installCommand {
		return install(context.Background(), args[1], args[2])
	}
	if len(args) > 0 {
		return errors.New("使い方: Tools/run agent-shell < <SessionStartのhookが受け取るJSON>")
	}
	var payload struct {
		Session string `json:"session_id"`
	}
	if err := json.NewDecoder(os.Stdin).Decode(&payload); err != nil {
		return err
	}
	home, err := Home()
	if err != nil || home == "" {
		return err
	}
	if err := Prepare(context.Background(), home); err != nil {
		if _, statErr := os.Stat(Entry(home)); statErr != nil {
			return err
		}
		fmt.Fprintf(os.Stderr, "ビルドを別のMacへ回すコマンドを新しくできないので、前のものを使います: %v\n", err)
	}
	environment := os.Getenv("CLAUDE_ENV_FILE")
	if environment == "" || !validSession.MatchString(payload.Session) {
		return errors.New("error: CLAUDE_ENV_FILEかsession_idがないので、sessionのPATHを変えられません")
	}
	bin := agentshim.Word(filepath.Join(home, agentshim.CommandsName))
	f, err := os.OpenFile(environment, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0644)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := fmt.Fprintf(f, "case \"$PATH\" in %s:*) ;; *) export PATH=%s:\"$PATH\" ;; esac\n", bin, bin); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(home, sessionsName, payload.Session), nil, 0644)
}
