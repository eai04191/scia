package agentshim

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"slices"
)

// Install は、commandsのコマンドだけをdirに置く。sourceは、Toolsのソースのフォルダー。使われている最中でも、置き換わる途中の状態を見せない。
func Install(ctx context.Context, source, dir string, commands []string) error {
	if err := os.MkdirAll(dir, 0755); err != nil {
		return err
	}
	incoming, err := os.MkdirTemp(dir, ".incoming-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	built := filepath.Join(incoming, "agent-shim")
	if err := Build(ctx, source, "agent-shim", built, "CGO_ENABLED=0"); err != nil {
		return err
	}
	for _, name := range commands {
		if err := os.Link(built, filepath.Join(incoming, name)); err != nil {
			return err
		}
		if err := os.Rename(filepath.Join(incoming, name), filepath.Join(dir, name)); err != nil {
			return err
		}
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return err
	}
	for _, e := range entries {
		if e.IsDir() || slices.Contains(commands, e.Name()) {
			continue
		}
		if err := os.Remove(filepath.Join(dir, e.Name())); err != nil {
			return err
		}
	}
	return nil
}

// Build は、sourceにあるToolsのソースから、コマンドを1つビルドする。
func Build(ctx context.Context, source, name, path string, environment ...string) error {
	cmd := exec.Command("go", "-C", source, "build", "-buildvcs=false", "-trimpath", "-ldflags=-s -w", "-o", path, "./cmd/"+name)
	cmd.Env = append(os.Environ(), environment...)
	cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
	return tool.WaitContext(ctx, cmd)
}
