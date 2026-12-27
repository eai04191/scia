package testdispatch

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

type remoteConfig struct {
	host, key string
	sims      []string
}

func loadConfig(path string) (remoteConfig, error) {
	// 既存の設定はshellの配列と変数展開を使うため、読み取りだけをBashに任せる。
	cmd := exec.Command("/bin/bash", "-eu", "-c", `source "$1"
: "${SCIA_REMOTE_HOST:?scia-remote-test.confにSCIA_REMOTE_HOSTを書く}"
: "${SCIA_REMOTE_KEY:?scia-remote-test.confにSCIA_REMOTE_KEYを書く}"
: "${SCIA_REMOTE_SIMS:?scia-remote-test.confにSCIA_REMOTE_SIMSを書く}"
printf '%s\0' "$SCIA_REMOTE_HOST" "$SCIA_REMOTE_KEY" "${SCIA_REMOTE_SIMS[@]}"`, "remote-config", path)
	cmd.Stderr = os.Stderr
	data, err := cmd.Output()
	if err != nil {
		return remoteConfig{}, err
	}
	fields := strings.Split(strings.TrimSuffix(string(data), "\x00"), "\x00")
	if len(fields) < 3 {
		return remoteConfig{}, fmt.Errorf("invalid remote test configuration")
	}
	return remoteConfig{fields[0], fields[1], fields[2:]}, nil
}
func quote(value string) string { return "'" + strings.ReplaceAll(value, "'", "'\"'\"'") + "'" }
func (c remoteConfig) ssh(script string) *exec.Cmd {
	return exec.Command("ssh", "-i", c.key, "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3", c.host, script)
}
func (c remoteConfig) output(script string) ([]byte, error) {
	cmd := c.ssh(script)
	cmd.Stderr = os.Stderr
	return cmd.Output()
}
func (c remoteConfig) run(script string) error {
	cmd := c.ssh(script)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return tool.WaitContext(context.Background(), cmd)
}

// 別のMacを使わない設定のとき、手元の枠に回すターゲットでは何も出さずに手元へ回す。
func (d dispatcher) explain(reason string) {
	if d.target == coreTarget {
		fmt.Fprintln(os.Stderr, "error: "+reason)
	}
}
func (d dispatcher) remote(ticket string, quiet bool) error {
	common, err := commonDir()
	if err != nil {
		return err
	}
	path := filepath.Join(common, "scia-remote-test.conf")
	if os.Getenv("SCIA_REMOTE_TEST") == "local" {
		d.explain("SCIA_REMOTE_TEST=localなので、別のMacへ送りません")
		return tool.ExitCode(75)
	}
	if _, err := os.Stat(path); os.IsNotExist(err) {
		d.explain(path + "がないので、別のMacへ送れません")
		return tool.ExitCode(75)
	} else if err != nil {
		return err
	}
	conf, err := loadConfig(path)
	if err != nil {
		return err
	}
	archCmd := conf.ssh("uname -m")
	archData, err := archCmd.Output()
	if err != nil {
		if !quiet {
			fmt.Fprintf(os.Stderr, "%s に届きません\n", conf.host)
		}
		return tool.ExitCode(69)
	}
	arch := strings.TrimSpace(string(archData))
	switch arch {
	case "arm64":
	case "x86_64":
		arch = "amd64"
	default:
		return fmt.Errorf("unsupported remote architecture: %s", arch)
	}
	data, err := tool.Output("Tools/run", "check-stamp", "tree")
	if err != nil {
		return err
	}
	tree := strings.TrimSpace(string(data))
	id := rand.Text()
	worker := "~/scia/jobs/worker-" + id
	binary, err := d.buildWorker(arch)
	if err != nil {
		return err
	}
	f, err := os.Open(binary)
	if err != nil {
		return err
	}
	upload := conf.ssh("mkdir -p ~/scia/jobs && cat > " + worker + " && chmod 700 " + worker)
	upload.Stdin = f
	var uploadErrors bytes.Buffer
	upload.Stderr = &uploadErrors
	err = tool.WaitContext(d.ctx, upload)
	f.Close()
	if err != nil {
		if d.ctx.Err() != nil {
			return context.Cause(d.ctx)
		}
		if !quiet {
			fmt.Fprint(os.Stderr, uploadErrors.String())
		}
		return tool.ExitCode(69)
	}
	defer func() { _ = conf.ssh("rm -f " + worker).Run() }()
	if !quiet {
		fmt.Fprintf(os.Stderr, "make %s を %s に依頼します（tree %.12s）\n", d.target, conf.host, tree)
	}
	team, err := developmentTeam()
	if err != nil {
		return err
	}
	branchData, err := exec.Command("git", "symbolic-ref", "--short", "-q", "HEAD").Output()
	branch := strings.TrimSpace(string(branchData))
	if err != nil {
		branch = "(detached HEAD)"
	}
	commitData, err := tool.Output("git", "rev-parse", "--short", "HEAD")
	if err != nil {
		return err
	}
	commit := strings.TrimSpace(string(commitData))
	dirty, err := tool.Output("git", "status", "--porcelain")
	if err != nil {
		return err
	}
	if len(bytes.TrimSpace(dirty)) > 0 {
		commit += "-dirty"
	}
	copyName := ""
	if d.front != "" {
		copyName = "queue"
	}
	args := append([]string{d.target, tree, id, team, branch, commit, copyName, d.testArgs}, conf.sims...)
	script := worker
	for _, arg := range args {
		script += " " + quote(arg)
	}
	status := d.transfer(conf, script, tree, id, ticket, quiet)
	if d.ctx.Err() != nil {
		return context.Cause(d.ctx)
	}
	switch status {
	case 0:
		if d.target == coreTarget {
			return nil
		}
		kinds := []string{d.target}
		if d.target == "check-test" {
			kinds = []string{"check", "test"}
		}
		for _, kind := range kinds {
			if err := d.run("Tools/run", "check-stamp", "record-remote", kind, tree); err != nil {
				return err
			}
		}
		_ = conf.fetchChecked(id)
		return nil
	case 75:
		return tool.ExitCode(75)
	case 255:
		if !quiet {
			fmt.Fprintf(os.Stderr, "error: 走らせている間に %s との接続が切れました\n", conf.host)
		}
		return tool.ExitCode(69)
	default:
		_ = conf.fetchFailed(id)
		return tool.ExitCode(2)
	}
}
func (d dispatcher) buildWorker(arch string) (string, error) {
	path := tool.Path("DerivedData/tools/remote-test-worker-" + arch)
	cmd := command("go", "-C", tool.Path("Tools"), "build", "-o", path, "./cmd/remote-test-worker")
	cmd.Env = append(os.Environ(), "GOOS=darwin", "GOARCH="+arch, "CGO_ENABLED=0")
	return path, tool.WaitContext(d.ctx, cmd)
}
func developmentTeam() (string, error) {
	data, err := os.ReadFile("Config/Local.xcconfig")
	if os.IsNotExist(err) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	re := regexp.MustCompile(`(?m)^\s*DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]+)\s*(?://.*)?$`)
	matches := re.FindAllSubmatch(data, -1)
	if len(matches) == 0 {
		return "", nil
	}
	return string(matches[len(matches)-1][1]), nil
}
func (d dispatcher) transfer(conf remoteConfig, script, tree, id, ticket string, quiet bool) int {
	archive := exec.Command("git", "archive", tree)
	archive.Stderr = os.Stderr
	read, write, err := os.Pipe()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	defer read.Close()
	archive.Stdout = write
	ssh := conf.ssh(script)
	ssh.Stdin = read
	if !quiet {
		ssh.Stderr = os.Stderr
	}
	lines, err := ssh.StdoutPipe()
	if err != nil {
		write.Close()
		return 1
	}
	if err := archive.Start(); err != nil {
		write.Close()
		return 1
	}
	write.Close()
	if err := ssh.Start(); err != nil {
		archive.Process.Kill()
		archive.Wait()
		return 1
	}
	var outputErr error
	sshDone := make(chan error, 1)
	go func() {
		outputErr = d.acceptance(lines, conf.host, ticket)
		sshDone <- ssh.Wait()
	}()
	var runErr error
	select {
	case runErr = <-sshDone:
	case <-d.ctx.Done():
		cancel := conf.ssh("kill -TERM \"$(cat ~/scia/jobs/" + id + ".pid)\"")
		if cancel.Run() != nil {
			_ = ssh.Process.Kill()
		}
		runErr = <-sshDone
	}
	read.Close()
	archiveErr := archive.Wait()
	if runErr == nil {
		if archiveErr != nil {
			return tool.Code(archiveErr)
		}
		if outputErr != nil {
			fmt.Fprintln(os.Stderr, outputErr)
			return 1
		}
	}
	return tool.Code(runErr)
}
func (d dispatcher) acceptance(reader io.Reader, host, ticket string) error {
	defer io.Copy(io.Discard, reader)
	scanner := bufio.NewScanner(reader)
	scanner.Buffer(make([]byte, 4096), 16*1024*1024)
	first := true
	for scanner.Scan() {
		line := scanner.Text()
		if first {
			first = false
			if ticket != "" {
				if err := os.Remove(ticket); err != nil && !os.IsNotExist(err) {
					return err
				}
			}
			if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), "place\tremote "+host+"\n"); err != nil {
				return err
			}
			if d.queued != 0 {
				if err := steptime.Record("wait-slot", d.queued, 0, time.Now().Unix()); err != nil {
					return err
				}
			}
			fmt.Println(line)
			continue
		}
		if strings.HasPrefix(line, "scia-step\t") {
			if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), strings.TrimPrefix(line, "scia-step\t")+"\n"); err != nil {
				return err
			}
		} else {
			fmt.Println(line)
		}
	}
	return scanner.Err()
}
func (c remoteConfig) extract(remote, dest string) error {
	ssh := c.ssh("tar -c -C " + remote + " .")
	ssh.Stderr = os.Stderr
	tar := exec.Command("tar", "-x", "-C", dest)
	tar.Stdout = os.Stdout
	tar.Stderr = os.Stderr
	read, write, err := os.Pipe()
	if err != nil {
		return err
	}
	defer read.Close()
	defer write.Close()
	ssh.Stdout = write
	tar.Stdin = read
	if err := ssh.Start(); err != nil {
		return err
	}
	if err := tar.Start(); err != nil {
		ssh.Process.Kill()
		ssh.Wait()
		return err
	}
	write.Close()
	sshErr := ssh.Wait()
	tarErr := tar.Wait()
	if sshErr != nil {
		return sshErr
	}
	return tarErr
}
func (c remoteConfig) fetchFailed(id string) error {
	remote := "~/scia/results/" + id
	names, err := c.output("ls " + remote + " 2>/dev/null")
	if err != nil || len(bytes.TrimSpace(names)) == 0 {
		return nil
	}
	dest := "DerivedData/test-logs"
	if err := os.MkdirAll(dest, 0755); err != nil {
		return err
	}
	if err := c.extract(remote, dest); err != nil {
		fmt.Fprintf(os.Stderr, "落ちた回の記録を受け取れませんでした。%s の %s に残っています\n", c.host, remote)
		return err
	}
	_ = c.run("rm -rf " + remote)
	absolute, err := filepath.Abs(dest)
	if err != nil {
		return err
	}
	for _, name := range strings.Fields(string(names)) {
		fmt.Printf("落ちた回の記録は%sに受け取りました\n", filepath.Join(absolute, name))
	}
	return nil
}
func (c remoteConfig) fetchChecked(id string) error {
	remote := "~/scia/apps/" + id
	if err := os.RemoveAll("DerivedData/checked"); err != nil {
		return err
	}
	if err := c.ssh("test -d " + remote).Run(); err != nil {
		fmt.Fprintln(os.Stderr, "確かめた中身のアプリを受け取れませんでした。手元でmake buildしてください")
		return err
	}
	if err := os.MkdirAll("DerivedData", 0755); err != nil {
		return err
	}
	incoming, err := os.MkdirTemp("DerivedData", "checked-incoming.")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	if err := c.extract(remote, incoming); err != nil {
		fmt.Fprintln(os.Stderr, "確かめた中身のアプリを受け取れませんでした。手元でmake buildしてください")
		return err
	}
	if err := os.Rename(incoming, "DerivedData/checked"); err != nil {
		return err
	}
	_ = c.run("rm -rf " + remote)
	absolute, err := filepath.Abs("DerivedData/checked/Scia.app")
	if err != nil {
		return err
	}
	fmt.Printf("確かめた中身のアプリは%sに受け取りました\n", absolute)
	return nil
}
