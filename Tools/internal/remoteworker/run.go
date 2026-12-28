package remoteworker

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/steptime"
	"scia.tools/internal/testwatch"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"time"
)

// 固まったテストを止めないと、入口は結果を返さず、枠もふさがったままになる。make checkなどの中のテストの出力はほかのファイルに書かれ、続いているかを見られないので、もっと長く待つ
const stallLimit = 60 * time.Second

var errTimeout = errors.New("timeout")

func (w *worker) receiveRequest() error {
	kind, payload, err := w.conn.Receive()
	if err != nil {
		return err
	}
	if kind != remotejob.KindRequest {
		return fmt.Errorf("unexpected frame: %q", kind)
	}
	if err := json.Unmarshal(payload, &w.request); err != nil {
		return err
	}
	r := w.request
	if !validTree.MatchString(r.Tree) || !validID.MatchString(r.ID) || (r.Supersedes != "" && !validID.MatchString(r.Supersedes)) {
		return fmt.Errorf("invalid tree or job ID")
	}
	if len(r.Command) == 0 || r.Limit <= 0 {
		return fmt.Errorf("invalid request")
	}
	for _, path := range slices.Concat([]string{filepath.Join(".", r.Dir)}, r.Include, r.Output) {
		if !filepath.IsLocal(path) {
			return fmt.Errorf("invalid path: %q", path)
		}
	}
	w.allowed, w.stallLimit = r.Slots, stallLimit
	if r.Report == remotejob.ReportSummary {
		w.stallLimit = testwatch.StallLimit
	}
	return nil
}

// localize は、文字列に出てくる手元の場所sourceを、作業コピーの場所rootに置き換える。
func localize(text, source, root string) string {
	if source == "" {
		return text
	}
	// /tmpと/varは、/privateの下へのシンボリックリンク。どちらの形でも書かれる。
	pattern := regexp.MustCompile("(/private)?" + regexp.QuoteMeta(strings.TrimPrefix(source, "/private")))
	var replaced strings.Builder
	end := 0
	for _, match := range pattern.FindAllStringIndex(text, -1) {
		if partOfName.MatchString(text[match[1]:]) {
			// 名前の先頭が同じだけの、ほかの場所
			continue
		}
		replaced.WriteString(text[end:match[0]] + root)
		end = match[1]
	}
	return replaced.String() + text[end:]
}

var partOfName = regexp.MustCompile(`^[^/\s'"` + "`" + `;:&|()<>]`)

// command は、頼まれたコマンドを、作業コピーの中で走らせる形にする。
func (w *worker) command() (*exec.Cmd, error) {
	var words, requested []string
	for _, word := range w.request.Command {
		words = append(words, strings.ReplaceAll(localize(word, w.request.Source, w.copy.root), remotejob.SimArgument, w.slot.sim))
	}
	for _, value := range w.request.Env {
		requested = append(requested, localize(value, w.request.Source, w.copy.root))
	}
	environment := os.Environ()
	if w.request.Commit != "" {
		environment = append(environment, "SCIA_GIT_BRANCH="+w.request.Branch, "SCIA_GIT_COMMIT="+w.request.Commit)
	}
	if w.request.Proof {
		var err error
		if words, err = w.proofCommand(requested, words); err != nil {
			return nil, err
		}
	} else {
		environment = append(environment, requested...)
	}
	cmd := exec.Command("caffeinate", append([]string{"-i"}, words...)...)
	cmd.Dir, cmd.Env = filepath.Join(w.copy.root, w.request.Dir), environment
	return cmd, nil
}

// check は、コマンドを走らせて終了コードを返す。止める必要がある間は、走らせながら見張る。
func (w *worker) check() (int, error) {
	name := "command"
	if w.request.Step != "" {
		name = w.request.Step
	}
	w.log = w.base("logs", w.request.Tree+"."+name+"."+w.request.ID+".log")
	log, err := os.Create(w.log)
	if err != nil {
		return 0, err
	}
	defer log.Close()
	if err := w.forgetOutputs(); err != nil {
		return 0, err
	}
	cmd, err := w.command()
	if err != nil {
		return 0, err
	}
	if w.request.Report == remotejob.ReportStream {
		w.output.setLog(log)
		defer w.output.setLog(nil)
		cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
		if w.request.Merged {
			cmd.Stderr = os.Stdout
		}
	} else {
		cmd.Stdout, cmd.Stderr = log, log
	}
	ctx, cancel := context.WithCancelCause(w.ctx)
	defer cancel(nil)
	start := time.Now()
	done := make(chan error, 1)
	go func() { done <- tool.WaitContext(ctx, cmd) }()
	limit := time.NewTimer(w.request.Limit)
	defer limit.Stop()
	ticker := time.NewTicker(3 * time.Second)
	defer ticker.Stop()
	stall := testwatch.Stall{}
	var size int64
	for {
		select {
		case err := <-done:
			stall.Stop()
			code := tool.Code(err)
			if ctx.Err() != nil {
				err = context.Cause(ctx)
				w.shutdown()
				if !errors.Is(err, errTimeout) {
					return 0, err
				}
				fmt.Printf("時間の上限（%d分）を超えたので止めました\n", int(w.request.Limit.Minutes()))
				code = remotejob.ExitTimeout
			}
			return code, steptime.Record(name, start.Unix(), code, time.Now().Unix())
		case <-limit.C:
			cancel(errTimeout)
		case <-ticker.C:
			if exists(paused) {
				cancel(refusal("別のMacが貸し出しを止めた"))
				continue
			}
			if info, err := log.Stat(); err == nil && info.Size() != size {
				size = info.Size()
				w.output.touch()
			}
			if !stall.Exceeds(w.stallLimit, time.Now()) {
				continue
			}
			if w.request.Report == remotejob.ReportSummary {
				fmt.Printf("テストを動かすプロセスが%d分たっても終わらないので、固まったとみなして止めます\n", int(w.stallLimit.Minutes()))
			} else if w.output.silence() >= w.stallLimit {
				fmt.Printf("テストを動かすプロセスが、%d秒の間何も出力しないので、固まったとみなして止めます\n", int(w.stallLimit.Seconds()))
			} else {
				continue
			}
			stall.Stop()
		}
	}
}

// execute は、準備の済んだ枠でコマンドを走らせ、結果を手元へ返す。
func (w *worker) execute() (remotejob.Event, error) {
	done := remotejob.Event{Name: remotejob.EventDone}
	w.output.setPaths(w.copy.root, w.request.Source)
	if _, err := os.Stat(filepath.Join(w.copy.root, w.request.Dir)); err != nil {
		return done, fmt.Errorf("走らせる場所がありません: %s", w.request.Dir)
	}
	code, err := w.check()
	if err != nil {
		return done, err
	}
	done.Code = code
	if code != 0 && !w.request.Proof {
		if done.Results, err = w.saveFailure(); err != nil {
			fmt.Fprintln(os.Stderr, err)
		}
	}
	switch w.request.Report {
	case remotejob.ReportCore:
		done.Code, err = w.printCore(code)
	case remotejob.ReportSummary:
		if code == 0 && w.request.KeepApp {
			w.keepApp()
		}
		err = w.printLog()
	default:
		done.Changed, err = w.sendChanges(code == 0)
	}
	if err == nil {
		err = w.sendOutput()
	}
	return done, err
}

// sendChanges は、コマンドが書き換えたファイルを差分で返す。
func (w *worker) sendChanges(succeeded bool) (int, error) {
	tree, err := w.copy.current()
	if err != nil || tree == w.request.Tree {
		return 0, err
	}
	names, err := w.copy.run("diff", "--name-only", "--no-renames", w.request.Tree, tree)
	if err != nil {
		return 0, err
	}
	count := strings.Count(names, "\n") + 1
	if !succeeded {
		return count, nil
	}
	cmd := w.copy.git("diff", "--binary", "--full-index", "--no-renames", w.request.Tree, tree)
	cmd.Stdout = w.conn.Writer(remotejob.KindPatch)
	cmd.Stderr = os.Stderr
	return count, tool.WaitContext(w.ctx, cmd)
}

// keepApp は、確かめた中身のアプリを、手元が受け取りに来るまで残す。
func (w *worker) keepApp() {
	checked := filepath.Join(w.copy.root, "DerivedData/checked")
	if !exists(checked) {
		return
	}
	if err := run(w.ctx, "cp", "-Rc", checked, w.base("apps", w.request.ID)); err != nil {
		fmt.Fprintln(os.Stderr, err)
	}
}
