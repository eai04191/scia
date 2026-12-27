package agentshim

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/tool"
)

// Install は、差し替えるコマンドをdirに置く。使われている最中でも、置き換わる途中の状態を見せない。
func Install(ctx context.Context, dir string) error {
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	incoming, err := os.MkdirTemp(dir, ".incoming-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	built := filepath.Join(incoming, "agent-shim")
	cmd := exec.Command("go", "-C", tool.Path("Tools"), "build", "-buildvcs=false", "-trimpath", "-ldflags=-s -w", "-o", built, "./cmd/agent-shim")
	cmd.Env = append(os.Environ(), "CGO_ENABLED=0")
	cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return err
	}
	for _, name := range buildcommand.Names {
		if err := os.Link(built, filepath.Join(incoming, name)); err != nil {
			return err
		}
		if err := os.Rename(filepath.Join(incoming, name), filepath.Join(dir, name)); err != nil {
			return err
		}
	}
	return nil
}
