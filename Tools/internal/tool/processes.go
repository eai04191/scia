package tool

import (
	"syscall"
	"time"
)

// Process は、動いている1つのプロセス。終わったプロセスのPIDはほかのプロセスに使い回されるので、起動した時刻も合わせて見分ける。
type Process struct {
	PID, Parent int
	// 実行ファイルの名前の、先頭の32バイトまで
	Name string
	// Ctrl-Zなどで止まっている
	Stopped bool
	// 起動した時刻の、秒とマイクロ秒
	started [2]uint64
}

// Same は、同じプロセスかを返す。
func (p Process) Same(other Process) bool { return p.PID == other.PID && p.started == other.started }

// Started は、起動した時刻を返す。
func (p Process) Started() time.Time {
	return time.Unix(int64(p.started[0]), int64(p.started[1])*int64(time.Microsecond))
}

func (p Process) running() bool {
	now, found := FindProcess(p.PID)
	return found && p.Same(now)
}

// Kill は、まだ動いているものを強制終了し、いなくなるまで待つ。
func Kill(processes []Process) {
	for _, p := range processes {
		if p.running() {
			_ = syscall.Kill(p.PID, syscall.SIGKILL)
		}
	}
	// カーネルの中で待っているプロセスは、強制終了もすぐには終わらない。
	deadline := time.Now().Add(10 * time.Second)
	for _, p := range processes {
		for p.running() && time.Now().Before(deadline) {
			time.Sleep(5 * time.Millisecond)
		}
	}
}

// Descendants は、pidのプロセスから起動され、まだ動いているものを、孫から先も含めて返す。別のプロセスグループに移ったものも含む。
func Descendants(pid int) []Process {
	var found []Process
	for _, child := range children(pid) {
		if p, ok := FindProcess(child); ok {
			found = append(found, p)
		}
		found = append(found, Descendants(child)...)
	}
	return found
}
