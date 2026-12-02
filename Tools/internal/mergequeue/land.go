package mergequeue

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"time"
)

func (q queue) rebase() error {
	if exec.Command("git", "merge-base", "--is-ancestor", "main", "HEAD").Run() == nil {
		return nil
	}
	head, err := output("rev-parse", "--short", "HEAD")
	if err != nil {
		return err
	}
	main, err := output("rev-parse", "--short", "main")
	if err != nil {
		return err
	}
	fmt.Printf("%s を main（%s）へrebaseします\n", head, main)
	if err := q.timed("rebase", "git", "rebase", "main"); err != nil {
		if q.ctx.Err() != nil {
			return context.Cause(q.ctx)
		}
		if abortErr := tool.Run("git", "rebase", "--abort"); abortErr != nil {
			return abortErr
		}
		return errorCode(3, "main へのrebaseがconflictしたので、取りやめて列を離れます。解決してから並び直してください")
	}
	return nil
}
func (q queue) humanReview() error {
	missing, err := tool.Output("Tools/run", "human-review", "missing", "HEAD", "main")
	if err != nil {
		return errorCode(1, "人が承認したかを調べられませんでした")
	}
	if strings.TrimSpace(string(missing)) != "" {
		head, err := output("rev-parse", "--short", "HEAD")
		if err != nil {
			return err
		}
		return errorCode(6, "%sの変更を人が承認していないので、列を離れます。ユーザーが自分の端末で Tools/run human-review approve %s を走らせて承認してから、並び直してください", strings.Join(strings.Fields(string(missing)), " "), head)
	}
	return nil
}
func (q queue) missingSteps() error {
	cmd := exec.Command("Tools/run", "generate-app-info", "--check")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	if err := tool.WaitContext(q.ctx, cmd); err != nil {
		if q.ctx.Err() != nil {
			return context.Cause(q.ctx)
		}
		return errorCode(4, "Config/app-info.jsonと書き出したものが合っていません")
	}
	missing, err := tool.Output("Tools/run", "check-stamp", "missing", "HEAD", "main")
	if err != nil {
		return errorCode(1, "通っていないものを調べられませんでした")
	}
	check, test := false, false
	for _, line := range strings.Split(string(missing), "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		switch fields[1] {
		case "check":
			check = true
		case "test":
			test = true
		}
	}
	target := ""
	switch {
	case check && test:
		target = "check-test"
	case check:
		target = "check"
	case test:
		target = "test"
	default:
		return nil
	}
	if err := q.timed(target, "Tools/run", "test-dispatch", "dispatch", target, "", "", "front"); err != nil {
		if q.ctx.Err() != nil {
			return context.Cause(q.ctx)
		}
		return errorCode(4, "make %s が落ちました", target)
	}
	return nil
}
func (q queue) fastForward() error {
	branch, err := output("symbolic-ref", "--short", "HEAD")
	if err != nil {
		return err
	}
	worktrees, err := output("worktree", "list", "--porcelain")
	if err != nil {
		return err
	}
	work := ""
	target := ""
	for _, line := range strings.Split(worktrees, "\n") {
		if strings.HasPrefix(line, "worktree ") {
			work = strings.TrimPrefix(line, "worktree ")
		}
		if line == "branch refs/heads/main" {
			target = work
			break
		}
	}
	args := []string{"fetch", ".", branch + ":main"}
	if target != "" {
		if err := requireClean(target); err != nil {
			return err
		}
		args = []string{"-C", target, "merge", "--ff-only", branch}
	}
	// mainを動かし始めたら、停止要求が来てもgitの完了までロックを保つ。
	cmd := exec.Command("git", args...)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Stdin = os.Stdin
	return tool.WaitContext(context.Background(), cmd)
}
func (q queue) land() (err error) {
	fmt.Println("番が来ました")
	if err := q.timing(q.queued, "wait", 0, ""); err != nil {
		return err
	}
	defer func() {
		if q.ctx.Err() == nil {
			return
		}
		for _, kind := range []string{"rebase-merge", "rebase-apply"} {
			path, e := output("rev-parse", "--git-path", kind)
			if e != nil {
				continue
			}
			if info, e := os.Stat(path); e == nil && info.IsDir() {
				_ = tool.Run("git", "rebase", "--abort")
				break
			}
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, "error: 止められたので、main へ入れずに終わります")
		}
	}()
	root, err := output("rev-parse", "--show-toplevel")
	if err != nil {
		return err
	}
	if err := requireClean(root); err != nil {
		return err
	}
	before := ""
	for {
		if q.ctx.Err() != nil {
			return context.Cause(q.ctx)
		}
		before, err = output("rev-parse", "main")
		if err != nil {
			return err
		}
		if err = q.rebase(); err != nil {
			return err
		}
		if err = q.humanReview(); err != nil {
			return err
		}
		if err = q.missingSteps(); err != nil {
			return err
		}
		after, err := output("rev-parse", "main")
		if err != nil {
			return err
		}
		if after == before {
			break
		}
		fmt.Println("main が動いたので、載せ直します")
	}
	if q.ctx.Err() != nil {
		return context.Cause(q.ctx)
	}
	if err = q.fastForward(); err != nil {
		return err
	}
	fmt.Println("main へ入れました:")
	cmd := exec.Command("git", "--no-pager", "log", "--oneline", before+"..main")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.WaitContext(context.Background(), cmd)
}
func Run(args []string) (err error) {
	if len(args) == 0 {
		return fmt.Errorf("使い方: Tools/run merge-queue run [<前提のbranch>...] | status")
	}
	common, err := output("rev-parse", "--path-format=absolute", "--git-common-dir")
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancelCause(context.Background())
	defer cancel(nil)
	signals := make(chan os.Signal, 4)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(signals)
	go func() {
		select {
		case s := <-signals:
			cancel(tool.ExitCode(128 + int(s.(syscall.Signal))))
		case <-ctx.Done():
		}
	}()
	q := queue{ctx: ctx, dir: filepath.Join(common, "scia-merge-queue"), queued: time.Now()}
	switch args[0] {
	case "status":
		entries, err := q.liveEntries()
		if err != nil {
			return err
		}
		for _, e := range entries {
			line := e.branch + "\t" + e.work
			if len(e.deps) > 0 {
				line += "\t前提: " + strings.Join(e.deps, " ")
			}
			fmt.Println(line)
		}
		return nil
	case "land":
		q.branch = os.Getenv("MERGE_QUEUE_BRANCH")
		when, err := strconv.ParseInt(os.Getenv("MERGE_QUEUE_QUEUED_AT"), 10, 64)
		if err != nil {
			return err
		}
		q.queued = time.Unix(when, 0)
		return q.land()
	case "run":
		for _, dep := range args[1:] {
			if _, err := output("rev-parse", "-q", "--verify", "refs/heads/"+dep); err != nil {
				return errorCode(1, "前提のbranch %s がありません", dep)
			}
		}
		root, err := output("rev-parse", "--show-toplevel")
		if err != nil {
			return err
		}
		if err := requireClean(root); err != nil {
			return err
		}
		q.branch, err = output("symbolic-ref", "--short", "HEAD")
		if err != nil {
			return err
		}
		me, err := q.enqueue(args[1:])
		if err != nil {
			return err
		}
		defer func() {
			os.Remove(me.path)
			logErr := q.timing(q.queued, "total", tool.Code(err), "")
			if err == nil {
				err = logErr
			}
		}()
		fmt.Printf("%s を列に並べました\n", q.branch)
		return q.waitAndLand(me)
	default:
		return fmt.Errorf("使い方: Tools/run merge-queue run [<前提のbranch>...] | status")
	}
}
