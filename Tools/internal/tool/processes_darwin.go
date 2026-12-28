package tool

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"strings"
	"syscall"
	"unsafe"
)

// /bin/psはsetuidなので、証明つきのレビューのsandboxの中では起動できない。proc_infoは、同じsandboxの中のプロセスなら読める。
const (
	sysProcInfo      = 336
	callListPIDs     = 1
	callPIDInfo      = 2
	listByParent     = 6
	flavorBSDInfo    = 3
	bsdInfoSize      = 136
	bsdInfoStatus    = 4
	bsdInfoParent    = 16
	bsdInfoName      = 64
	bsdInfoNameEnd   = 96
	bsdInfoStarted   = 120
	statusStopped    = 4
	maximumProcesses = 16384
)

func procInfo(call, pid, flavor int, buffer []byte) (int, error) {
	n, _, errno := syscall.Syscall6(sysProcInfo, uintptr(call), uintptr(pid), uintptr(flavor), 0, uintptr(unsafe.Pointer(&buffer[0])), uintptr(len(buffer)))
	if errno != 0 {
		return 0, errno
	}
	return int(n), nil
}

func children(pid int) []int {
	buffer := make([]byte, 4*maximumProcesses)
	n, err := procInfo(callListPIDs, listByParent, pid, buffer)
	if err != nil {
		return nil
	}
	var pids []int
	for i := 0; i+4 <= n; i += 4 {
		pids = append(pids, int(binary.NativeEndian.Uint32(buffer[i:])))
	}
	return pids
}

// Orphans は、このプロセスと同じセッションで動いていて、起動した側が先に終わったものを返す。別のMacのworkerは、接続ごとに別のセッションで走るので、ほかの回のものは含まない。
func Orphans() []Process {
	session, err := syscall.Getsid(0)
	if err != nil {
		return nil
	}
	var found []Process
	for _, pid := range children(1) {
		if other, err := syscall.Getsid(pid); err != nil || other != session {
			continue
		}
		if p, ok := FindProcess(pid); ok {
			found = append(found, p)
		}
	}
	return found
}

// FindProcess は、動いているプロセスを返す。終わったものと、親が終わりを受け取っていないだけのものは返さない。
func FindProcess(pid int) (Process, bool) {
	buffer := make([]byte, bsdInfoSize)
	if n, err := procInfo(callPIDInfo, pid, flavorBSDInfo, buffer); err != nil || n != bsdInfoSize {
		return Process{}, false
	}
	name, _, _ := bytes.Cut(buffer[bsdInfoName:bsdInfoNameEnd], []byte{0})
	return Process{
		PID:     pid,
		Parent:  int(binary.NativeEndian.Uint32(buffer[bsdInfoParent:])),
		Name:    string(name),
		Stopped: binary.NativeEndian.Uint32(buffer[bsdInfoStatus:]) == statusStopped,
		started: [2]uint64{binary.NativeEndian.Uint64(buffer[bsdInfoStarted:]), binary.NativeEndian.Uint64(buffer[bsdInfoStarted+8:])},
	}, true
}

// Arguments は、動いているプロセスの実行ファイルのパスと引数を返す。psの出力では、空白を含む引数の区切りが分からない。
func Arguments(pid int) (path string, args []string, err error) {
	const kern, procargs2 = 1, 49
	name := [3]int32{kern, procargs2, int32(pid)}
	data := make([]byte, 1<<20)
	size := uintptr(len(data))
	if _, _, errno := syscall.Syscall6(syscall.SYS___SYSCTL, uintptr(unsafe.Pointer(&name[0])), uintptr(len(name)), uintptr(unsafe.Pointer(&data[0])), uintptr(unsafe.Pointer(&size)), 0, 0); errno != 0 {
		return "", nil, errno
	}
	if size < 4 {
		return "", nil, fmt.Errorf("プロセス%dの引数を読めない", pid)
	}
	// 引数の数、実行ファイルのパス、いくつかの0のバイト、引数の順に並ぶ。
	count := int(binary.NativeEndian.Uint32(data))
	first, rest, _ := bytes.Cut(data[4:size], []byte{0})
	args = strings.Split(string(bytes.TrimLeft(rest, "\x00")), "\x00")
	if count == 0 || len(args) < count {
		return "", nil, fmt.Errorf("プロセス%dの引数を読めない", pid)
	}
	return string(first), args[:count], nil
}
