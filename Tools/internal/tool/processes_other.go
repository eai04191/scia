//go:build !darwin

package tool

import "errors"

// SciaのビルドとテストはmacOSでしか走らない。ほかのOSでは、hookと、GitHub Actionsのubuntuで走るツールがビルドできればよい。
func children(int) []int { return nil }

func Orphans() []Process { return nil }

func FindProcess(int) (Process, bool) { return Process{}, false }

func Arguments(int) (path string, args []string, err error) {
	return "", nil, errors.New("プロセスの引数は、macOSでしか読めない")
}
