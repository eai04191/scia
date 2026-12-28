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
	"scia.tools/internal/agentshim"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strings"
	"sync"
	"time"
)

// 送る中身の上限。ビルドの結果などを.gitignoreで除いていない場所を、丸ごと送り始めないようにする。
const packLimit = 500 << 20

// place は、頼まれた場所。
type place struct {
	// 走らせる場所
	cwd string
	// 送る範囲。空なら、cwdのあるgitの作業ツリーか、Sciaの複製の全体
	root string
	// 送る範囲の中身を信用しない。範囲の外を読めないsandboxの中でgitを動かす
	untrusted bool
}

// newPlace は、今いる場所から見たcwdで走らせる依頼の場所を返す。rootは、送る範囲として渡されたフォルダー。
func newPlace(cwd, root string) (place, error) {
	var p place
	cwd, err := filepath.Abs(cwd)
	if err != nil {
		return p, err
	}
	if p.cwd, err = filepath.EvalSymlinks(cwd); err != nil || root == "" {
		return p, err
	}
	if p.root, err = filepath.Abs(root); err != nil {
		return p, err
	}
	if p.root, err = filepath.EvalSymlinks(p.root); err != nil {
		return p, err
	}
	return p, agentshim.CheckRoot(p.root)
}

// snapshot は、頼まれたときの中身。枠を待ったあとや、切れてやり直すときも、同じものを送る。計算し直すと、待つ間に書きかけた内容が混ざる。
type snapshot struct {
	place
	// rootから見た、走らせる場所
	dir string
	// 中身を置く使い捨てのリポジトリのあるフォルダー。rootがgitの作業ツリーなら空
	temporary string
	// Sciaの共有の.git
	shared string

	tree, branch, commit string
	// Sciaのリポジトリでない
	foreign bool
}

func (s *snapshot) close() {
	if s.temporary != "" {
		_ = os.RemoveAll(s.temporary)
	}
}

// 信用しない中身を読むgitに許すこと。OSとXcodeのほかに読めるのは、送る範囲と、共有の.gitにある中身と、使い捨てのリポジトリだけ。送る範囲がシンボリックリンクに替わっていても、リンクの先は読めない。
const readerProfile = `(version 1)
(deny default)
(allow process-exec* process-fork process-info* sysctl-read)
(allow signal (target same-sandbox))
(allow file-read-metadata file-test-existence file-map-executable file-ioctl)
(allow file-read-data (literal "/") (subpath "/System") (subpath "/usr") (subpath "/Library/Apple") (subpath "/Library/Developer") (subpath "/Applications") (subpath "/dev") (subpath "/private/var/db/timezone"))
(allow file-write-data (literal "/dev/null"))
(allow file-read-data (path-ancestors (param "ROOT")) (subpath (param "ROOT")) (subpath (param "OBJECTS")))
(allow file-read* file-write* (subpath (param "TEMPORARY")))`

// realGit は、/usr/bin/gitが起動する本体の場所を返す。/usr/bin/gitは、本体を探すのに、sandboxの中から読めないキャッシュを使う。
var realGit = sync.OnceValue(func() string {
	data, err := exec.Command("/usr/bin/xcrun", "-f", "git").Output()
	if err != nil {
		return "/usr/bin/git"
	}
	return strings.TrimSpace(string(data))
})

// git は、中身を読み書きするgitのコマンドを返す。
func (s *snapshot) git(args ...string) *exec.Cmd {
	cmd := exec.Command("git", args...)
	if s.untrusted {
		sandbox := []string{"-D", "ROOT=" + s.root, "-D", "OBJECTS=" + s.sharedObjects(), "-D", "TEMPORARY=" + s.temporary, "-p", readerProfile, realGit()}
		cmd = exec.Command("/usr/bin/sandbox-exec", append(sandbox, args...)...)
	}
	cmd.Dir = s.root
	cmd.Stderr = os.Stderr
	if s.temporary != "" {
		// 範囲の中の.gitの設定も、人ごとの設定も使わない。設定にあるフィルターなどのコマンドが、中身を読むだけの処理で走るため。
		cmd.Env = append(os.Environ(), "GIT_DIR="+s.repository(), "GIT_WORK_TREE="+s.root, "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL="+os.DevNull)
	}
	if s.untrusted {
		cmd.Env = append(cmd.Env, "HOME="+s.temporary, "XDG_CONFIG_HOME="+s.temporary)
	}
	return cmd
}
func (s *snapshot) repository() string    { return filepath.Join(s.temporary, "git") }
func (s *snapshot) sharedObjects() string { return filepath.Join(s.shared, "objects") }
func (s *snapshot) output(args ...string) (string, error) {
	data, err := s.git(args...).Output()
	return strings.TrimSpace(string(data)), err
}

// takeSnapshot は、頼まれた場所の中身を記録する。sharedは、Sciaの共有の.git。
func takeSnapshot(p place, shared string) (*snapshot, error) {
	s := &snapshot{place: p, shared: shared}
	if err := s.take(); err != nil {
		s.close()
		return nil, err
	}
	return s, nil
}

var nestedRepository = regexp.MustCompile(`(?m)^commit (.*)$`)

func (s *snapshot) take() error {
	if s.root == "" {
		s.root = agentshim.CopyOf(s.cwd)
	}
	if s.root == "" {
		cmd := exec.Command("git", "rev-parse", "--show-toplevel")
		cmd.Dir = s.cwd
		data, err := cmd.Output()
		if err != nil {
			return fmt.Errorf("error: gitのリポジトリの外なので、送る範囲を--root <フォルダー>で渡してください: %s", s.cwd)
		}
		s.root = strings.TrimSpace(string(data))
	} else if err := s.prepareRepository(); err != nil {
		return err
	} else if err := s.checkContents(); err != nil {
		return err
	}
	var err error
	if s.dir, err = filepath.Rel(s.root, s.cwd); err != nil || !filepath.IsLocal(s.dir) {
		return fmt.Errorf("error: 今いる場所が、送る範囲（%s）の外です: %s", s.root, s.cwd)
	}
	if s.tree, err = s.currentTree(); err != nil {
		return err
	}
	// 入れ子のリポジトリは、中身ではなくcommitのハッシュだけがtreeに入る。
	entries, err := s.output("ls-tree", "-r", "--full-tree", "--format=%(objecttype) %(path)", s.tree)
	if err != nil {
		return err
	}
	if m := nestedRepository.FindStringSubmatch(entries); m != nil {
		return nestedError(m[1])
	}
	s.foreign = s.untrusted || !exists(filepath.Join(s.root, "project.yml")) || !exists(filepath.Join(s.root, "Packages/SciaCore/Package.swift"))
	if s.temporary != "" {
		return nil
	}
	return s.describe()
}
func (s *snapshot) currentTree() (string, error) { return checkstamp.TreeOf(s.git, s.temporary) }
func nestedError(path string) error {
	return fmt.Errorf("error: 入れ子のgitのリポジトリの中身は送れません。使うプロジェクトのフォルダーに移って--rootにそのフォルダーを渡すか、.gitを除いた複製にしてください: %s", path)
}

// checkContents は、使い捨てのリポジトリに中身を書き出す前に、送れるものかを調べる。scratchpadのいちばん上などを渡されると、書き出すだけで数GBになる。
func (s *snapshot) checkContents() error {
	data, err := s.git("ls-files", "-z", "--others", "--exclude-standard").Output()
	if err != nil {
		return err
	}
	size := int64(0)
	for _, path := range strings.Split(string(data), "\x00") {
		if strings.HasSuffix(path, "/") {
			return nestedError(path)
		}
		if info, err := os.Lstat(filepath.Join(s.root, path)); err == nil && info.Mode().IsRegular() {
			size += info.Size()
		}
	}
	if size > packLimit {
		return fmt.Errorf("error: 送る範囲の中身が500MBを超えています（%dMB）。要るファイルだけを入れたフォルダーを作り、そこから頼んでください: %s", size>>20, s.root)
	}
	return nil
}

// prepareRepository は、rootの下のファイルからtreeを作るための、使い捨てのリポジトリを用意する。
// Sciaのファイルの複製なら、共有の.gitにある中身を参照して、書き出す量と送る量を減らす。
func (s *snapshot) prepareRepository() error {
	// 一時フォルダーは、中身を書いたsandboxの中からも書き換えられることがある。
	parent := filepath.Join(s.shared, "scia-test-slots/snapshots")
	if err := os.MkdirAll(parent, 0755); err != nil {
		return err
	}
	removeAbandoned(parent, "")
	var err error
	if s.temporary, err = os.MkdirTemp(parent, ""); err != nil {
		return err
	}
	if err := s.git("init", "-q").Run(); err != nil {
		return err
	}
	if err := os.WriteFile(filepath.Join(s.repository(), "objects/info/alternates"), []byte(s.sharedObjects()+"\n"), 0644); err != nil {
		return err
	}
	return os.WriteFile(filepath.Join(s.repository(), "info/exclude"), []byte(strings.Join(remotejob.IgnoredOutputs, "\n")+"\n"), 0644)
}

// removeAbandoned は、強制終了した入口がdirectoryに残した、名前がprefixで始まる使い捨てのものを消す。
func removeAbandoned(directory, prefix string) {
	entries, err := os.ReadDir(directory)
	if err != nil {
		return
	}
	for _, e := range entries {
		if info, err := e.Info(); err == nil && strings.HasPrefix(e.Name(), prefix) && time.Since(info.ModTime()) > 24*time.Hour {
			_ = os.RemoveAll(filepath.Join(directory, e.Name()))
		}
	}
}

// describe は、アプリに出すbranchとcommitを読む。まだcommitのないリポジトリでは空のままにする。
func (s *snapshot) describe() error {
	if s.git("rev-parse", "--verify", "-q", "HEAD").Run() != nil {
		return nil
	}
	var err error
	if s.branch, err = s.output("symbolic-ref", "--short", "-q", "HEAD"); err != nil {
		s.branch = "(detached HEAD)"
	}
	if s.commit, err = s.output("rev-parse", "--short", "HEAD"); err != nil {
		return err
	}
	head, err := s.output("rev-parse", "HEAD^{tree}")
	if err != nil {
		return err
	}
	if head != s.tree {
		s.commit += "-dirty"
	}
	return nil
}

// checkDirectory は、頼まれた場所が送る中身に入っているかを確かめる。
func (s *snapshot) checkDirectory() error {
	if s.dir == "." || s.git("cat-file", "-e", s.tree+":"+s.dir).Run() == nil {
		return nil
	}
	return fmt.Errorf("error: 今いる場所は.gitignoreの対象か空なので、送る中身に入りません。その下だけを送るときは、--root <フォルダー>を渡してください: %s", s.dir)
}

// ignoredPath は、今いる場所から見たパスを、送る中身のいちばん上から見たパスにする。中身に入っているものは、指定しなくても送り、書き換われば反映するので、受け付けない。
func (s *snapshot) ignoredPath(path string) (string, error) {
	absolute := path
	if !filepath.IsAbs(path) {
		absolute = filepath.Join(s.cwd, path)
	}
	if parent, err := filepath.EvalSymlinks(filepath.Dir(absolute)); err == nil {
		absolute = filepath.Join(parent, filepath.Base(absolute))
	}
	relative, err := filepath.Rel(s.root, absolute)
	if err != nil || !filepath.IsLocal(relative) || relative == "." {
		return "", fmt.Errorf("error: 送る範囲（%s）の外です: %s", s.root, path)
	}
	query := relative
	if _, err := os.Lstat(absolute); os.IsNotExist(err) {
		// 「.build/」のような決まりは、まだないものには、末尾に/を付けないと一致しない。
		query += "/"
	}
	if err := s.git("check-ignore", "-q", "--", query).Run(); tool.Code(err) == 1 {
		return "", fmt.Errorf("error: .gitignoreの対象でないので、指定しなくても送り、書き換われば反映します: %s", path)
	} else if err != nil {
		return "", err
	}
	return relative, nil
}

// reaches は、別のMacで走るテストが、pathを、このMacと同じものとして読み書きできるかを返す。.gitignoreの対象は、送らず、受け取らない。
func (s *snapshot) reaches(path string) bool {
	if agentshim.OnlyOnThisMac(path, s.root) {
		return false
	}
	if !filepath.IsAbs(path) {
		return true
	}
	_, err := s.ignoredPath(path)
	return err != nil
}

// pack は、中身のうち、相手にないものをwriterに書く。writerに書けなければunsentErrorを返す。havesは、相手にそろっている中身。
func (s *snapshot) pack(ctx context.Context, haves []string, writer io.Writer) error {
	// 手元にない中身は、違いを取る相手にできない。
	check := s.git("cat-file", "--batch-check=%(objectname) %(objecttype)")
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
	cmd := s.git("pack-objects", "--revs", "--thin", "--stdout", "--delta-base-offset", "-q")
	cmd.Stdin = strings.NewReader(revisions)
	limited := &limitedWriter{writer: writer, left: packLimit}
	cmd.Stdout = limited
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	err = tool.WaitContext(ctx, cmd)
	if limited.left < 0 {
		return errPackTooLarge
	}
	if limited.failed != nil {
		// 書き込み先が閉じると、gitはシグナルで終わる。
		return unsentError{limited.failed}
	}
	if err != nil {
		return fmt.Errorf("git pack-objects: %w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

var errPackTooLarge = errors.New("error: 送る中身が500MBを超えました。ビルドの結果など、要らないものを.gitignoreで除いてください")

// unsentError は、手元の中身ではなく、相手との接続の側の失敗。
type unsentError struct{ error }

type limitedWriter struct {
	writer io.Writer
	left   int64
	// writerに書けなかった理由
	failed error
}

func (w *limitedWriter) Write(data []byte) (int, error) {
	if w.left -= int64(len(data)); w.left < 0 {
		return 0, errPackTooLarge
	}
	n, err := w.writer.Write(data)
	if err != nil {
		w.failed = err
	}
	return n, err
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
