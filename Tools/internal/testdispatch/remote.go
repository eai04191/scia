package testdispatch

import (
	"bytes"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"sync"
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
	return exec.Command("ssh", "-i", c.key, "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=10", "-o", "ServerAliveCountMax=3", "-o", "Compression=yes", c.host, script)
}

// worker は、別のMacで動かす実行ファイル。中身のハッシュを名前にして置き、同じものは2度送らない。
type worker struct{ path, hash string }

// BuildWorker は、sourceにあるToolsのソースから、別のMacで動かす実行ファイルをビルドする。
func BuildWorker(ctx context.Context, source, path string) error {
	return agentshim.Build(ctx, source, WorkerName, path, "GOOS=darwin", "GOARCH=arm64", "CGO_ENABLED=0")
}

// WorkerName は、別のMacで動かす実行ファイルの名前。
const WorkerName = "remote-test-worker"

// findWorker は、別のMacで動かす実行ファイルを用意する。agentのシェルで使う入口には、同じソースからビルドしたものが隣にある。
func findWorker(ctx context.Context) (worker, error) {
	path := ""
	if home := installedHome(); home != "" {
		path = filepath.Join(home, WorkerName)
	} else {
		path = tool.Path("DerivedData/tools", WorkerName+"-arm64")
		if err := BuildWorker(ctx, tool.Path("Tools"), path); err != nil {
			return worker{}, err
		}
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return worker{}, err
	}
	return worker{path, fmt.Sprintf("%x", sha256.Sum256(data))}, nil
}
func (w worker) remotePath() string { return "~/scia/workers/" + w.hash }

// sshの終了コード
const (
	// 別のMacにworkerがない
	missingWorker = 97
	// つながらなかったか、途中で切れた
	sshFailed = 255
)

// upload は、workerを送る。途中で切れた中身を置かないよう、全部届いたことを確かめてから名前を付ける。
func (w worker) upload(ctx context.Context, conf remoteConfig) error {
	data, err := os.ReadFile(w.path)
	if err != nil {
		return err
	}
	var packed bytes.Buffer
	writer := gzip.NewWriter(&packed)
	if _, err := writer.Write(data); err != nil {
		return err
	}
	if err := writer.Close(); err != nil {
		return err
	}
	cmd := conf.ssh(fmt.Sprintf(`mkdir -p ~/scia/workers && t=$(mktemp ~/scia/workers/incoming.XXXXXX) && gzip -dc > "$t" && [ "$(shasum -a 256 < "$t" | cut -c1-64)" = %s ] && chmod 700 "$t" && mv "$t" %s`, w.hash, w.remotePath()))
	cmd.Stdin = &packed
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return fmt.Errorf("%w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

type outcome int

const (
	// 結果が出たか、別のMacの都合で走らせられなかった。codeを返して終える
	finished outcome = iota
	busy
	refused
	// 枠を取る前か、走っている途中で、つながらなくなった
	unreachable
)

type result struct {
	outcome outcome
	code    int
	reason  string
	// 枠を取って、走らせ始めていた
	accepted bool
	results  bool
	changed  int
	patch    []byte
	output   []string
}

// session は、1本のsshで依頼を送り、結果を受け取るまで。
type session struct {
	d       *dispatcher
	conn    *remotejob.Conn
	job     *job
	allowed func() ([]string, error)

	// 別のMacの返事を待つのをやめる
	abort func()

	mutex    sync.Mutex
	slots    []string
	accepted bool
}

// attempt は、別のMacにつなぎ、枠が空くのを待って走らせる。allowedは、今使ってよい枠を返す。
func (d *dispatcher) attempt(j *job, allowed func() ([]string, error)) (result, error) {
	slots, err := allowed()
	if err != nil {
		return result{}, err
	}
	r, err := d.connect(j, slots, allowed)
	if err != nil || r.outcome != unreachable || r.code != missingWorker {
		return r, err
	}
	if err := d.worker.upload(d.ctx, d.conf); err != nil {
		if d.ctx.Err() != nil {
			return result{}, context.Cause(d.ctx)
		}
		if tool.Code(err) == sshFailed {
			return result{outcome: unreachable, reason: err.Error()}, nil
		}
		fmt.Fprintf(d.stderr, "error: 別のMacに実行ファイルを置けないので、走らせられませんでした: %v\n", err)
		return result{code: remotejob.ExitRemoteFault}, d.reachability.reached()
	}
	return d.connect(j, slots, allowed)
}
func (d *dispatcher) connect(j *job, slots []string, allowed func() ([]string, error)) (result, error) {
	path := d.worker.remotePath()
	ssh := d.conf.ssh(fmt.Sprintf("[ -x %s ] || exit %d; exec %s job", path, missingWorker, path))
	stdin, err := ssh.StdinPipe()
	if err != nil {
		return result{}, err
	}
	stdout, err := ssh.StdoutPipe()
	if err != nil {
		return result{}, err
	}
	var stderr bytes.Buffer
	ssh.Stderr = &stderr
	// 手元で中断したとき、別のMacの回を止めて片付けを待つ間、sshは残す。
	ssh.SysProcAttr = detached()
	if err := ssh.Start(); err != nil {
		return result{}, err
	}
	s := &session{d: d, conn: remotejob.NewConn(stdout, stdin), job: j, allowed: allowed, slots: slots, abort: func() { _ = ssh.Process.Kill() }}
	stop := make(chan struct{})
	var helpers sync.WaitGroup
	helpers.Go(func() { s.keepAlive(stop) })
	request := j.request
	request.Slots = slots
	r, err := result{}, s.conn.SendJSON(remotejob.KindRequest, request)
	if err == nil {
		r, err = s.receive()
	}
	close(stop)
	helpers.Wait()
	stdin.Close()
	if err == nil {
		// 結果は受け取ったので、別のMacの片付けは待たない。
		_ = ssh.Process.Kill()
		_ = ssh.Wait()
		return r, nil
	}
	timer := time.AfterFunc(5*time.Second, func() { _ = ssh.Process.Kill() })
	code := tool.Code(ssh.Wait())
	timer.Stop()
	if d.ctx.Err() != nil {
		return result{}, context.Cause(d.ctx)
	}
	var local localError
	if errors.As(err, &local) {
		return result{}, local.error
	}
	// workerは、手元の入口が30秒より長く止まっていても、接続を失ったとみなす。
	if code != sshFailed && code != missingWorker && code != remotejob.ExitLost {
		fmt.Fprintf(d.stderr, "error: 別のMacのworkerが途中で終わりました（%v）\n%s", err, stderr.String())
		return result{code: remotejob.ExitRemoteFault}, nil
	}
	return result{outcome: unreachable, code: code, reason: lastLine(stderr.String()), accepted: s.accepted}, nil
}

// localError は、手元の側の失敗。再接続しても直らない。
type localError struct{ error }

func (e localError) Unwrap() error { return e.error }
func lastLine(text string) string {
	lines := strings.Split(strings.TrimSpace(text), "\n")
	return lines[len(lines)-1]
}

// keepAlive は、つながっていることと、待っている間に変わった使ってよい枠を、別のMacへ伝える。
func (s *session) keepAlive(stop <-chan struct{}) {
	poll := time.NewTicker(200 * time.Millisecond)
	defer poll.Stop()
	sent := time.Now()
	canceled := s.d.ctx.Done()
	var deadline <-chan time.Time
	for {
		select {
		case <-stop:
			return
		case <-canceled:
			canceled = nil
			_ = s.conn.Send(remotejob.KindCancel, nil)
			deadline = time.After(30 * time.Second)
		case <-deadline:
			s.abort()
			return
		case <-poll.C:
			if slots, changed := s.changedSlots(); changed {
				_ = s.conn.Send(remotejob.KindSlots, []byte(strings.Join(slots, " ")))
			}
			if time.Since(sent) >= remotejob.AliveInterval {
				sent = time.Now()
				_ = s.conn.Send(remotejob.KindAlive, nil)
			}
		}
	}
}
func (s *session) changedSlots() ([]string, bool) {
	s.mutex.Lock()
	defer s.mutex.Unlock()
	if s.accepted {
		return nil, false
	}
	slots, err := s.allowed()
	if err != nil || slices.Equal(slots, s.slots) {
		return nil, false
	}
	s.slots = slots
	return slots, true
}
func (s *session) receive() (result, error) {
	var patch []byte
	var output []string
	ctx, cancel := context.WithCancelCause(s.d.ctx)
	files, received := make(chan []byte), make(chan error, 1)
	receiving := false
	defer func() {
		cancel(errors.New("別のMacとの接続が切れました"))
		if receiving {
			<-received
		}
	}()
	for {
		kind, payload, err := s.conn.Receive()
		if err != nil {
			return result{}, err
		}
		switch kind {
		case remotejob.KindStdout:
			if _, err := s.d.stdout.Write(payload); err != nil {
				return result{}, localError{err}
			}
		case remotejob.KindStderr:
			_, _ = s.d.stderr.Write(payload)
		case remotejob.KindPatch:
			patch = append(patch, payload...)
		case remotejob.KindFiles:
			select {
			case files <- payload:
			case err := <-received:
				receiving = false
				return result{}, localError{err}
			}
			if len(payload) == 0 {
				err := <-received
				receiving = false
				if err != nil {
					return result{}, localError{err}
				}
			}
		case remotejob.KindEvent:
			var event remotejob.Event
			if err := json.Unmarshal(payload, &event); err != nil {
				return result{}, err
			}
			switch event.Name {
			case remotejob.EventBusy:
				return result{outcome: busy}, nil
			case remotejob.EventRefused:
				return result{outcome: refused, reason: event.Text}, nil
			case remotejob.EventOutput:
				output, receiving = event.Output, true
				go func() {
					stream := remotejob.NewStream(ctx, files)
					err := remotejob.Receive(ctx, stream, s.job.snapshot.root, s.job.incoming(output), output)
					stream.Close()
					received <- err
				}()
				continue
			case remotejob.EventDone:
				if event.Text != "" {
					fmt.Fprintf(s.d.stderr, "error: 別のMacで走らせられませんでした: %s\n", event.Text)
				}
				return result{code: event.Code, results: event.Results, changed: event.Changed, patch: patch, output: output}, nil
			}
			if err := s.handle(event); err != nil {
				return result{}, err
			}
		}
	}
}
func (s *session) handle(event remotejob.Event) error {
	switch event.Name {
	case remotejob.EventHello:
		if err := s.d.reachability.reached(); err != nil {
			return localError{err}
		}
		if local := remotejob.XcodeBuild(); event.Xcode != "" && local != "" && event.Xcode != local {
			fmt.Fprintf(s.d.stderr, "Xcodeのバージョンが違います（このMacは%s、別のMacは%s）\n", local, event.Xcode)
		}
	case remotejob.EventAccepted:
		s.mutex.Lock()
		first := !s.accepted
		s.accepted = true
		s.mutex.Unlock()
		if first {
			if err := s.d.accepted(s.job, event); err != nil {
				return localError{err}
			}
		}
	case remotejob.EventNeed:
		if err := s.job.snapshot.pack(s.d.ctx, event.Trees, s.conn.Writer(remotejob.KindPack)); errors.Is(err, errPackTooLarge) {
			return localError{err}
		} else if err != nil && len(event.Trees) == 0 {
			return localError{err}
		}
		return s.conn.Send(remotejob.KindPack, nil)
	case remotejob.EventInclude:
		file, err := os.Open(s.job.files)
		if err != nil {
			return localError{err}
		}
		defer file.Close()
		if _, err := io.Copy(s.conn.Writer(remotejob.KindFiles), file); err != nil {
			return err
		}
		return s.conn.Send(remotejob.KindFiles, nil)
	case remotejob.EventStep:
		if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), event.Text+"\n"); err != nil {
			return localError{err}
		}
	}
	return nil
}

// Sciaの作業ツリーで、受け取ったものを、全部がそろうまで置くフォルダー
const incomingParent = "DerivedData"

// incoming は、受け取ったものを、全部がそろうまで置く場所を返す。入れ替えるだけで済むよう、置き先と同じボリュームにする。作業ツリーの中身として送られないよう、.gitignoreの対象の隣に置く。
func (j *job) incoming(output []string) string {
	dir := filepath.Dir(output[0])
	if !j.snapshot.foreign {
		dir = incomingParent
	}
	return filepath.Join(j.snapshot.root, dir, ".incoming-"+j.request.ID)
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

// fetchFailed は、落ちた回の記録をrootのDerivedData/test-logsに受け取る。
func (c remoteConfig) fetchFailed(root, id string) error {
	remote := "~/scia/results/" + id
	names, err := c.output("ls " + remote)
	if err != nil {
		return err
	}
	dest := filepath.Join(root, "DerivedData/test-logs")
	if err := os.MkdirAll(dest, 0755); err != nil {
		return err
	}
	if err := c.extract(remote, dest); err != nil {
		fmt.Fprintf(os.Stderr, "落ちた回の記録を受け取れませんでした。%s の %s に残っています\n", c.host, remote)
		return err
	}
	_ = c.run("rm -rf " + remote)
	for _, name := range strings.Fields(string(names)) {
		fmt.Fprintf(os.Stderr, "落ちた回の記録は%sに受け取りました\n", filepath.Join(dest, name))
	}
	return nil
}

// fetchChecked は、確かめた中身のアプリを、rootのDerivedData/checkedに受け取る。
func (c remoteConfig) fetchChecked(root, id string) error {
	remote := "~/scia/apps/" + id
	checked := filepath.Join(root, "DerivedData/checked")
	if err := os.RemoveAll(checked); err != nil {
		return err
	}
	if err := c.ssh("test -d " + remote).Run(); err != nil {
		fmt.Fprintln(os.Stderr, "確かめた中身のアプリを受け取れませんでした。手元でmake buildしてください")
		return err
	}
	incoming, err := os.MkdirTemp(filepath.Join(root, "DerivedData"), "checked-incoming.")
	if err != nil {
		return err
	}
	defer os.RemoveAll(incoming)
	if err := c.extract(remote, incoming); err != nil {
		fmt.Fprintln(os.Stderr, "確かめた中身のアプリを受け取れませんでした。手元でmake buildしてください")
		return err
	}
	if err := os.Rename(incoming, checked); err != nil {
		return err
	}
	_ = c.run("rm -rf " + remote)
	fmt.Fprintf(os.Stderr, "確かめた中身のアプリは%sに受け取りました\n", filepath.Join(checked, "Scia.app"))
	return nil
}
