package tool

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
)

type ExitCode int

func (e ExitCode) Error() string { return fmt.Sprintf("exit status %d", e) }
func Main(run func([]string) error) {
	if err := run(os.Args[1:]); err != nil {
		var code ExitCode
		if errors.As(err, &code) {
			os.Exit(int(code))
		}
		var child *exec.ExitError
		if errors.As(err, &child) {
			os.Exit(Code(child))
		}
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
func Root() string                { return os.Getenv("SCIA_TOOLS_ROOT") }
func Path(parts ...string) string { return filepath.Join(append([]string{Root()}, parts...)...) }
func Output(name string, args ...string) ([]byte, error) {
	cmd := exec.Command(name, args...)
	cmd.Stderr = os.Stderr
	return cmd.Output()
}
func Run(name string, args ...string) error {
	cmd := exec.Command(name, args...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return Wait(cmd)
}

func SelfTest(args []string, pkg, success string) (bool, error) {
	if len(args) != 1 || args[0] != "--self-test" {
		return false, nil
	}
	cmd := exec.Command("go", "-C", Path("Tools"), "test", "./internal/"+pkg)
	output, err := cmd.CombinedOutput()
	if err != nil {
		fmt.Fprint(os.Stderr, string(output))
		return true, err
	}
	fmt.Println(success)
	return true, nil
}
