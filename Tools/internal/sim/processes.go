package sim

import (
	"fmt"
	"os"
	"regexp"
	"scia.tools/internal/regex"
	"strconv"
	"strings"
)

type process struct {
	parent  int
	command string
}

func parseProcesses(text string) (map[int]process, []int, error) {
	result := map[int]process{}
	var order []int
	lineRE := regexp.MustCompile(`^\s*(\d+)\s+(\d+)\s+(.*)$`)
	for _, line := range strings.Split(text, "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		m := lineRE.FindStringSubmatch(line)
		if m == nil {
			return nil, nil, fmt.Errorf("invalid process row: %s", line)
		}
		pid, err := strconv.Atoi(m[1])
		if err != nil {
			return nil, nil, err
		}
		parent, err := strconv.Atoi(m[2])
		if err != nil {
			return nil, nil, err
		}
		result[pid] = process{parent, m[3]}
		order = append(order, pid)
	}
	return result, order, nil
}
func ancestors(procs map[int]process, pid int) []int {
	var result []int
	seen := map[int]bool{}
	for pid > 1 {
		p, ok := procs[pid]
		if !ok {
			break
		}
		if _, ok = procs[p.parent]; !ok || seen[p.parent] {
			break
		}
		pid = p.parent
		seen[pid] = true
		result = append(result, pid)
	}
	return result
}
func busyProcs(sim, exclude string) (string, error) {
	d, err := findDevice(sim)
	if err != nil {
		return "", err
	}
	text, err := output("ps", "-axo", "pid=,ppid=,command=")
	if err != nil {
		return "", err
	}
	procs, order, err := parseProcesses(text)
	if err != nil {
		return "", err
	}
	caller := os.Getpid()
	mine := map[int]bool{caller: true}
	for _, p := range ancestors(procs, caller) {
		mine[p] = true
	}
	for pid := range procs {
		for _, a := range ancestors(procs, pid) {
			if a == caller {
				mine[pid] = true
			}
		}
	}
	pattern := regex.MustCompile(regexp.QuoteMeta(d.Name) + `(?![0-9])|` + regexp.QuoteMeta(d.UDID))
	agent := regexp.MustCompile(`/claude-code/.*/MacOS/claude `)
	app := regexp.MustCompile(`^/Applications/Claude\.app/Contents/MacOS/Claude\b`)
	bookkeeping := regexp.MustCompile(`(?:Tools/run sim|/sim) (acquire|release|ready|status|busy|leased|destination|__[a-z_]+)( |$)`)
	var found []string
	for _, pid := range order {
		p := procs[pid]
		if mine[pid] || !pattern.Has(p.command) {
			continue
		}
		booted := strings.HasPrefix(p.command, "launchd_sim ")
		parents := ancestors(procs, pid)
		for _, a := range parents {
			if strings.HasPrefix(procs[a].command, "launchd_sim ") {
				booted = true
			}
		}
		if booted || bookkeeping.MatchString(p.command) {
			continue
		}
		ownerApp := false
		for _, a := range parents {
			if agent.MatchString(procs[a].command) {
				break
			}
			if app.MatchString(procs[a].command) {
				ownerApp = true
				break
			}
		}
		if ownerApp {
			continue
		}
		where := "不明"
		cwd, _ := quiet("lsof", "-a", "-p", strconv.Itoa(pid), "-d", "cwd", "-Fn")
		for _, line := range strings.Split(cwd, "\n") {
			if strings.HasPrefix(line, "n") {
				where = line[1:]
				break
			}
		}
		top, _ := quiet("git", "-C", where, "rev-parse", "--show-toplevel")
		if exclude != "" && top == exclude {
			continue
		}
		r := []rune(p.command)
		found = append(found, fmt.Sprintf("%d %s: %s", pid, where, string(r[:min(160, len(r))])))
	}
	return strings.Join(found, "\n"), nil
}
func runningTests(sim string) (string, error) {
	procs, err := output("ps", "-axo", "command=")
	if err != nil {
		return "", err
	}
	if !strings.Contains(procs, "test-on-sim") {
		return "", nil
	}
	busy, err := busyProcs(sim, "")
	if err != nil {
		return "", err
	}
	var lines []string
	pattern := regexp.MustCompile(`test-on-sim .*SIM=`)
	for _, line := range strings.Split(busy, "\n") {
		if pattern.MatchString(line) {
			lines = append(lines, line)
		}
	}
	return strings.Join(lines, "\n"), nil
}
