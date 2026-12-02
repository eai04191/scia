package mergequeue

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"time"
)

type entry struct {
	path, pid, branch, work string
	deps                    []string
}
type queue struct {
	ctx         context.Context
	dir, branch string
	queued      time.Time
}

func output(args ...string) (string, error) {
	b, e := tool.Output("git", args...)
	return strings.TrimSpace(string(b)), e
}
func errorCode(code int, format string, args ...any) error {
	fmt.Fprintf(os.Stderr, "error: "+format+"\n", args...)
	return tool.ExitCode(code)
}
func requireClean(path string) error {
	text, err := output("-C", path, "status", "--porcelain")
	if err != nil {
		return err
	}
	if text != "" {
		return errorCode(2, "%s に未commitの変更があるので、入れません", path)
	}
	return nil
}
func readEntry(path string) (entry, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return entry{}, err
	}
	lines := strings.Split(string(data), "\n")
	if len(lines) < 4 {
		return entry{}, fmt.Errorf("invalid queue entry: %s", path)
	}
	return entry{path, lines[0], lines[1], lines[2], strings.Fields(lines[3])}, nil
}
func (q queue) liveEntries() ([]entry, error) {
	paths, err := filepath.Glob(filepath.Join(q.dir, "[0-9]*"))
	if err != nil {
		return nil, err
	}
	var entries []entry
	for _, path := range paths {
		e, err := readEntry(path)
		if err != nil {
			if os.IsNotExist(err) {
				continue
			}
			return nil, err
		}
		out, err := exec.Command("ps", "-p", e.pid, "-o", "command=").Output()
		if err == nil && strings.Contains(string(out), "merge-queue") {
			entries = append(entries, e)
			continue
		}
		fmt.Fprintf(os.Stderr, "%s のプロセスがもういないので、列から外します\n", e.branch)
		if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
			return nil, err
		}
	}
	return entries, nil
}
func (q queue) enqueue(deps []string) (entry, error) {
	if err := os.MkdirAll(q.dir, 0755); err != nil {
		return entry{}, err
	}
	lock, err := tool.Lock(q.ctx, filepath.Join(q.dir, ".lock"), -1)
	if err != nil {
		return entry{}, err
	}
	defer lock.Close()
	seq := 0
	data, err := os.ReadFile(filepath.Join(q.dir, ".seq"))
	if err == nil {
		seq, err = strconv.Atoi(strings.TrimSpace(string(data)))
	}
	if err != nil && !os.IsNotExist(err) {
		return entry{}, err
	}
	seq++
	if err := os.WriteFile(filepath.Join(q.dir, ".seq"), []byte(fmt.Sprintln(seq)), 0644); err != nil {
		return entry{}, err
	}
	work, err := output("rev-parse", "--show-toplevel")
	if err != nil {
		return entry{}, err
	}
	e := entry{filepath.Join(q.dir, fmt.Sprintf("%010d", seq)), strconv.Itoa(os.Getpid()), q.branch, work, deps}
	tmp := filepath.Join(q.dir, ".tmp-"+e.pid)
	if err := os.WriteFile(tmp, []byte(fmt.Sprintf("%s\n%s\n%s\n%s\n", e.pid, e.branch, e.work, strings.Join(deps, " "))), 0644); err != nil {
		return entry{}, err
	}
	defer os.Remove(tmp)
	return e, os.Rename(tmp, e.path)
}
func merged(branch string) bool {
	return exec.Command("git", "merge-base", "--is-ancestor", "refs/heads/"+branch, "main").Run() == nil
}
func ready(e entry) bool {
	for _, dep := range e.deps {
		if !merged(dep) {
			return false
		}
	}
	return true
}
func (q queue) waitAndLand(me entry) error {
	absentSince := map[string]time.Time{}
	shown := ""
	for {
		if err := q.ctx.Err(); err != nil {
			return context.Cause(q.ctx)
		}
		for _, dep := range me.deps {
			if _, err := output("rev-parse", "-q", "--verify", "refs/heads/"+dep); err != nil {
				return errorCode(1, "前提のbranch %s がなくなりました", dep)
			}
		}
		entries, err := q.liveEntries()
		if err != nil {
			return err
		}
		if !slices.ContainsFunc(entries, func(e entry) bool { return e.path == me.path }) {
			return errorCode(1, "自分の並びが列から消えたので、終わります。並び直してください")
		}
		var expired []string
		for _, dep := range me.deps {
			absent := !merged(dep) && !slices.ContainsFunc(entries, func(e entry) bool { return e.branch == dep })
			if !absent {
				delete(absentSince, dep)
				continue
			}
			since, exists := absentSince[dep]
			if !exists {
				absentSince[dep] = time.Now()
			} else if time.Since(since) >= 10*time.Minute {
				expired = append(expired, dep)
			}
		}
		if len(expired) > 0 {
			return errorCode(5, "前提の %s が、列にもmainにもないまま10分経ったので、列を離れます", strings.Join(expired, " "))
		}
		ahead := false
		for _, e := range entries {
			if e.path == me.path {
				break
			}
			if ready(e) {
				ahead = true
				break
			}
		}
		message := "前提の " + strings.Join(me.deps, " ") + " がmainに入るのを待っています"
		if ready(me) {
			message = "前に番を待つものが並んでいます"
			if !ahead {
				lock, err := tool.Lock(q.ctx, filepath.Join(q.dir, ".turn"), 0)
				if err == nil {
					defer lock.Close()
					return q.land()
				}
				if tool.Code(err) != 75 {
					return err
				}
				message = "ほかの並びがmainへ入れているので、待っています"
			}
		}
		if shown != message {
			fmt.Println(message)
			shown = message
		}
		timer := time.NewTimer(3 * time.Second)
		select {
		case <-q.ctx.Done():
			timer.Stop()
			return context.Cause(q.ctx)
		case <-timer.C:
		}
	}
}
func (q queue) writeTiming(start int64, phase, seconds, result, place string) error {
	line := fmt.Sprintf("%s\t%s\t%s\t%s\t%s", time.Unix(start, 0).Format("2006-01-02T15:04:05-0700"), q.branch, phase, seconds, result)
	if place != "" {
		line += "\t" + place
	}
	return steptime.Append(filepath.Join(q.dir, "timing.log"), line+"\n")
}
func (q queue) timing(start time.Time, phase string, code int, place string) error {
	result := strconv.Itoa(code)
	if code == 0 {
		result = "ok"
	}
	return q.writeTiming(start.Unix(), phase, strconv.FormatInt(time.Now().Unix()-start.Unix(), 10), result, place)
}
func (q queue) timed(phase, name string, args ...string) error {
	f, err := os.CreateTemp("", "scia-steps-")
	if err != nil {
		return err
	}
	f.Close()
	defer os.Remove(f.Name())
	start := time.Now()
	cmd := exec.Command(name, args...)
	cmd.Env = append(os.Environ(), "SCIA_STEP_LOG="+f.Name())
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	runErr := tool.WaitContext(q.ctx, cmd)
	place := ""
	data, err := os.ReadFile(f.Name())
	if err != nil {
		return err
	}
	for _, line := range strings.Split(strings.TrimSpace(string(data)), "\n") {
		if line == "" {
			continue
		}
		fields := strings.Split(line, "\t")
		if fields[0] == "place" && len(fields) == 2 {
			place = fields[1]
			continue
		}
		if len(fields) != 4 {
			return fmt.Errorf("invalid timing row: %q", line)
		}
		when, err := strconv.ParseInt(fields[0], 10, 64)
		if err != nil {
			return err
		}
		if err := q.writeTiming(when, phase+"/"+fields[1], fields[2], fields[3], place); err != nil {
			return err
		}
	}
	if err := q.timing(start, phase, tool.Code(runErr), place); err != nil {
		return err
	}
	return runErr
}
