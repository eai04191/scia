package testdispatch

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// class は、依頼の優先度。小さいほど先に走らせる。
type class int

const (
	// mainへの取り込み
	classFront class = iota
	// 一部のテスト、アプリのビルドなど
	classShort
	// make check、make test、make check-test
	classLong
)

// queue は、順番待ちのチケットを置くフォルダー。チケットは名前の順に並び、名前の最後の「-」のあとは、待っているプロセスのPID。
//
//	0000000000-<PID>                  mainへの取り込み
//	0000000000.<番号><q|d>-<PID>      短いもの。qは端末の要らないもの、dは端末の要るもの
//	<番号>-<PID>                      長いもの
//
// mainを取り込んでいないbranchの入口は、短いものを知らない。名前の順で先頭のチケットだけが進み、PIDのプロセスが入口でなければチケットを消す。その決まりで並べても、短いものが長いものより先になる名前にしてある。
type queue struct {
	dir string
	// 待っているプロセスが入口だと確かめた時刻。見るたびにpsを起動しない
	verified map[string]time.Time
}

type ticket struct {
	path  string
	class class
	// 短いもの専用の枠も使える
	quick bool
}

var shortTicket = regexp.MustCompile(`^0000000000\.\d{10}([qd])-\d+$`)

func parseTicket(path string) ticket {
	name := filepath.Base(path)
	t := ticket{path: path, class: classLong}
	if m := shortTicket.FindStringSubmatch(name); m != nil {
		t.class, t.quick = classShort, m[1] == "q"
	} else if strings.HasPrefix(name, "0000000000-") {
		t.class = classFront
	}
	return t
}
func newQueue(dir string) queue { return queue{dir, map[string]time.Time{}} }
func (q queue) join(ctx context.Context, class class, quick bool) (ticket, error) {
	if err := os.MkdirAll(q.dir, 0755); err != nil {
		return ticket{}, err
	}
	if class == classFront {
		t := parseTicket(filepath.Join(q.dir, fmt.Sprintf("%010d-%d", 0, os.Getpid())))
		return t, t.hold()
	}
	lock, err := tool.Lock(ctx, filepath.Join(q.dir, ".lock"), -1)
	if err != nil {
		return ticket{}, err
	}
	defer lock.Close()
	number := 0
	data, err := os.ReadFile(filepath.Join(q.dir, ".seq"))
	if err == nil {
		number, err = strconv.Atoi(strings.TrimSpace(string(data)))
	}
	if err != nil && !os.IsNotExist(err) {
		return ticket{}, err
	}
	number++
	if err := os.WriteFile(filepath.Join(q.dir, ".seq"), []byte(fmt.Sprintln(number)), 0644); err != nil {
		return ticket{}, err
	}
	name := fmt.Sprintf("%010d-%d", number, os.Getpid())
	if class == classShort {
		kind := "d"
		if quick {
			kind = "q"
		}
		name = fmt.Sprintf("0000000000.%010d%s-%d", number, kind, os.Getpid())
	}
	t := parseTicket(filepath.Join(q.dir, name))
	return t, t.hold()
}

// hold は、チケットを置く。置いてあればそのままにする。
func (t ticket) hold() error { return os.WriteFile(t.path, nil, 0644) }
func (t ticket) leave() error {
	if err := os.Remove(t.path); err != nil && !os.IsNotExist(err) {
		return err
	}
	return nil
}

// waiting は、待っているチケットを順に返す。待っていたプロセスがいなくなったものは消す。
func (q queue) waiting() ([]ticket, error) {
	entries, err := os.ReadDir(q.dir)
	if err != nil {
		return nil, err
	}
	var tickets []ticket
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, ".") {
			continue
		}
		t := parseTicket(filepath.Join(q.dir, name))
		if q.alive(name) {
			tickets = append(tickets, t)
			continue
		}
		if err := t.leave(); err != nil {
			return nil, err
		}
	}
	return tickets, nil
}

func (q queue) alive(name string) bool {
	pid := name[strings.LastIndex(name, "-")+1:]
	if time.Since(q.verified[name]) < 10*time.Second {
		n, err := strconv.Atoi(pid)
		return err == nil && syscall.Kill(n, 0) == nil
	}
	out, err := exec.Command("ps", "-p", pid, "-o", "command=").Output()
	if err != nil || !strings.Contains(string(out), "test-dispatch") {
		return false
	}
	q.verified[name] = time.Now()
	return true
}

// slots は、tが今使ってよい別のMacの枠を返す。枠の種類ごとに、それを使える依頼のうち先頭のものだけが使える。
func (t ticket) slots(tickets []ticket) []string {
	var allowed []string
	for _, other := range tickets {
		if !other.quick {
			continue
		}
		if other.path == t.path {
			allowed = append(allowed, remotejob.SlotQuick)
		}
		break
	}
	if len(tickets) > 0 && tickets[0].path == t.path {
		allowed = append(allowed, remotejob.SlotDevice)
	}
	return allowed
}
