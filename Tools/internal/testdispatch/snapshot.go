package testdispatch

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
)

// 送る中身の上限。ビルドの結果などを.gitignoreで除いていない場所を、丸ごと送り始めないようにする。
const packLimit = 500 << 20

// snapshot は、頼まれたときの中身。枠を待ったあとや、切れてやり直すときも、同じものを送る。計算し直すと、待つ間に書きかけた内容が混ざる。
type snapshot struct {
	// 送る中身のいちばん上と、そこから見た、頼まれた場所
	root, dir string
	// 中身を置いたgitのリポジトリを指す環境変数。rootがworktreeなら空
	env []string
	// envの指すリポジトリを消す
	close func()

	tree, branch, commit string
	// Sciaのリポジトリでない
	foreign bool
}

func git(root string, env []string, args ...string) *exec.Cmd {
	cmd := exec.Command("git", args...)
	cmd.Dir = root
	cmd.Env = append(os.Environ(), env...)
	cmd.Stderr = os.Stderr
	return cmd
}
func gitOutput(root string, env []string, args ...string) (string, error) {
	data, err := git(root, env, args...).Output()
	return strings.TrimSpace(string(data)), err
}

var nestedRepository = regexp.MustCompile(`(?m)^commit (.*)$`)

// takeSnapshot は、今いる場所の中身を記録する。rootを渡すと、gitのリポジトリではない場所として、その下のファイルを全部入れる。sharedは、Sciaの共有の.git。
func takeSnapshot(root, shared string) (*snapshot, error) {
	cwd, err := os.Getwd()
	if err != nil {
		return nil, err
	}
	if cwd, err = filepath.EvalSymlinks(cwd); err != nil {
		return nil, err
	}
	s := &snapshot{close: func() {}}
	if root == "" {
		cmd := exec.Command("git", "rev-parse", "--show-toplevel")
		data, err := cmd.Output()
		if err != nil {
			return nil, fmt.Errorf("error: gitのリポジトリの外なので、送る範囲を--root <フォルダー>で渡してください: %s", cwd)
		}
		s.root = strings.TrimSpace(string(data))
	} else {
		if s.root, err = filepath.Abs(root); err != nil {
			return nil, err
		}
		if s.root, err = filepath.EvalSymlinks(s.root); err != nil {
			return nil, err
		}
		if err := s.prepareRepository(shared); err != nil {
			s.close()
			return nil, err
		}
	}
	if s.dir, err = filepath.Rel(s.root, cwd); err != nil || !filepath.IsLocal(s.dir) {
		s.close()
		return nil, fmt.Errorf("error: 今いる場所が、送る範囲（%s）の外です: %s", s.root, cwd)
	}
	if s.tree, err = checkstamp.TreeOf(s.root, s.env); err != nil {
		s.close()
		return nil, err
	}
	// 入れ子のリポジトリは、中身ではなくcommitのハッシュだけがtreeに入る。
	entries, err := gitOutput(s.root, s.env, "ls-tree", "-r", "--full-tree", "--format=%(objecttype) %(path)", s.tree)
	if err != nil {
		s.close()
		return nil, err
	}
	if m := nestedRepository.FindStringSubmatch(entries); m != nil {
		s.close()
		return nil, fmt.Errorf("error: 入れ子のgitのリポジトリの中身は送れません。送る範囲をその中だけにするか、.gitを除いた複製にしてください: %s", m[1])
	}
	s.foreign = !exists(filepath.Join(s.root, "project.yml")) || !exists(filepath.Join(s.root, "Packages/SciaCore/Package.swift"))
	if s.env != nil {
		return s, nil
	}
	if err := s.describe(); err != nil {
		return nil, err
	}
	return s, nil
}

// prepareRepository は、rootの下のファイルからtreeを作るための、使い捨てのリポジトリを用意する。
// Sciaのファイルの複製なら、共有の.gitにある中身を参照して、送る量を減らす。
func (s *snapshot) prepareRepository(shared string) error {
	dir, err := os.MkdirTemp("", "scia-snapshot-")
	if err != nil {
		return err
	}
	s.close = func() { _ = os.RemoveAll(dir) }
	gitDir := filepath.Join(dir, "git")
	// 人ごとの設定にあるフィルターなどを、中身を読むだけの処理で走らせない。
	s.env = []string{"GIT_DIR=" + gitDir, "GIT_WORK_TREE=" + s.root, "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=" + os.DevNull}
	if err := git(s.root, s.env, "init", "-q").Run(); err != nil {
		return err
	}
	if shared != "" {
		if err := os.WriteFile(filepath.Join(gitDir, "objects/info/alternates"), []byte(filepath.Join(shared, "objects")+"\n"), 0644); err != nil {
			return err
		}
	}
	return os.WriteFile(filepath.Join(gitDir, "info/exclude"), []byte(strings.Join(remotejob.IgnoredOutputs, "\n")+"\n"), 0644)
}

// checkDirectory は、頼まれた場所が送る中身に入っているかを確かめる。
func (s *snapshot) checkDirectory() error {
	if s.dir == "." || git(s.root, s.env, "cat-file", "-e", s.tree+":"+s.dir).Run() == nil {
		return nil
	}
	return fmt.Errorf("error: 今いる場所は.gitignoreの対象か空なので、送る中身に入りません: %s", s.dir)
}

// ignoredPath は、今いる場所から見たパスを、送る中身のいちばん上から見たパスにする。中身に入っているものは、指定しなくても送り、書き換われば反映するので、受け付けない。
func (s *snapshot) ignoredPath(path string) (string, error) {
	absolute := path
	if !filepath.IsAbs(path) {
		absolute = filepath.Join(s.root, s.dir, path)
	}
	if parent, err := filepath.EvalSymlinks(filepath.Dir(absolute)); err == nil {
		absolute = filepath.Join(parent, filepath.Base(absolute))
	}
	relative, err := filepath.Rel(s.root, absolute)
	if err != nil || !filepath.IsLocal(relative) || relative == "." {
		return "", fmt.Errorf("error: 送る範囲（%s）の外です: %s", s.root, path)
	}
	cmd := git(s.root, s.env, "check-ignore", "-q", "--", relative)
	if err := cmd.Run(); tool.Code(err) == 1 {
		return "", fmt.Errorf("error: .gitignoreの対象でないので、指定しなくても送り、書き換われば反映します: %s", path)
	} else if err != nil {
		return "", err
	}
	return relative, nil
}

var (
	readVariable = regexp.MustCompile(`"([A-Za-z_][A-Za-z0-9_]*)"`)
	// どのMacにもあり、値がそのMacのものでないと困る環境変数
	machineVariables = []string{"DEVELOPER_DIR", "HOME", "LANG", "LOGNAME", "OLDPWD", "PATH", "PWD", "SHELL", "SHLVL", "SSH_AUTH_SOCK", "TERM", "TMPDIR", "USER"}
)

// environment は、今設定されている環境変数のうち、別のMacでも同じ値で走らせるものを返す。送る中身のSwiftのコードが名前で読むものと、xcodebuildがテストに渡すもの。
// 全部を渡すと、このMacにしかない場所を指す値や、トークンまで届く。
func (s *snapshot) environment() ([]string, error) {
	names := map[string]bool{}
	data, err := git(s.root, s.env, "grep", "--untracked", "-hoE", `(environment\[|getenv\()"[A-Za-z_][A-Za-z0-9_]*"`, "--", "*.swift").Output()
	if err != nil && tool.Code(err) != 1 {
		return nil, err
	}
	for _, m := range readVariable.FindAllSubmatch(data, -1) {
		names[string(m[1])] = true
	}
	for _, name := range machineVariables {
		delete(names, name)
	}
	var values []string
	for _, value := range os.Environ() {
		name, _, _ := strings.Cut(value, "=")
		if names[name] || strings.HasPrefix(name, "TEST_RUNNER_") {
			values = append(values, value)
		}
	}
	return values, nil
}

// describe は、アプリに出すbranchとcommitを読む。まだcommitのないリポジトリでは空のままにする。
func (s *snapshot) describe() error {
	if exec.Command("git", "-C", s.root, "rev-parse", "--verify", "-q", "HEAD").Run() != nil {
		return nil
	}
	branch, err := exec.Command("git", "-C", s.root, "symbolic-ref", "--short", "-q", "HEAD").Output()
	if err != nil {
		branch = []byte("(detached HEAD)")
	}
	s.branch = strings.TrimSpace(string(branch))
	if s.commit, err = gitOutput(s.root, nil, "rev-parse", "--short", "HEAD"); err != nil {
		return err
	}
	head, err := gitOutput(s.root, nil, "rev-parse", "HEAD^{tree}")
	if err != nil {
		return err
	}
	if head != s.tree {
		s.commit += "-dirty"
	}
	return nil
}

// pack は、中身のうち、相手にないものをwriterに書く。havesは、相手にそろっている中身。
func (s *snapshot) pack(ctx context.Context, haves []string, writer io.Writer) error {
	// 手元にない中身は、違いを取る相手にできない。
	check := git(s.root, s.env, "cat-file", "--batch-check=%(objectname) %(objecttype)")
	check.Stdin = strings.NewReader(strings.Join(haves, "\n"))
	data, err := check.Output()
	if err != nil {
		return err
	}
	revisions := s.tree + "\n"
	for _, line := range strings.Split(string(data), "\n") {
		have, kind, _ := strings.Cut(line, " ")
		if kind != "tree" {
			continue
		}
		if have == s.tree {
			return nil
		}
		revisions += "^" + have + "\n"
	}
	cmd := git(s.root, s.env, "pack-objects", "--revs", "--thin", "--stdout", "--delta-base-offset", "-q")
	cmd.Stdin = strings.NewReader(revisions)
	limited := &limitedWriter{writer: writer, left: packLimit}
	cmd.Stdout = limited
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	err = tool.WaitContext(ctx, cmd)
	if limited.left < 0 {
		return errPackTooLarge
	}
	if err != nil {
		return fmt.Errorf("git pack-objects: %w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

var errPackTooLarge = errors.New("error: 送る中身が500MBを超えました。ビルドの結果など、要らないものを.gitignoreで除いてください")

type limitedWriter struct {
	writer io.Writer
	left   int64
}

func (w *limitedWriter) Write(data []byte) (int, error) {
	if w.left -= int64(len(data)); w.left < 0 {
		return 0, errPackTooLarge
	}
	return w.writer.Write(data)
}
func exists(path string) bool { _, err := os.Stat(path); return err == nil }

var teamSetting = regexp.MustCompile(`(?m)^\s*DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]+)\s*(?://.*)?$`)

func (s *snapshot) developmentTeam() (string, error) {
	data, err := os.ReadFile(filepath.Join(s.root, "Config/Local.xcconfig"))
	if os.IsNotExist(err) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	matches := teamSetting.FindAllSubmatch(data, -1)
	if len(matches) == 0 {
		return "", nil
	}
	return string(matches[len(matches)-1][1]), nil
}
