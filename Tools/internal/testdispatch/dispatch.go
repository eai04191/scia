package testdispatch

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/checkstamp"
	"scia.tools/internal/localrun"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/steptime"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"time"
)

const usage = `使い方: Tools/run test-dispatch dispatch <check|test|check-test> '<SIM>' '<ONLY>' [front]
        Tools/run test-dispatch remote <check|test|check-test>
        Tools/run test-dispatch remote test-core [--filter <正規表現>]...
        Tools/run test-dispatch remote [--root <フォルダー>] [--include <パス>]... [--output <パス>]... -- [<名前>=<値>]... <コマンド> [<引数>]...
        Tools/run test-dispatch make <makeの引数>...
        Tools/run test-dispatch serve <複製> <フォルダー>`

// SciaCoreのテストだけを走らせるターゲット
const coreTarget = "test-core"

const (
	shortLimit = 30 * time.Minute
	longLimit  = time.Hour
)

type dispatcher struct {
	ctx context.Context
	// 走らせたコマンドの出力と、このツールの表示の出力先
	stdout, stderr io.Writer
	// Sciaの共有の.git
	shared string
	// 順番待ちのチケットと、このMacの枠のロックを置くフォルダー
	slots string
	conf  remoteConfig
	// 別のMacの設定がある
	configured bool
	// SCIA_REMOTE_TEST=local
	localOnly bool
	worker    worker
	// 取っているこのMacの枠のロック
	slot *os.File

	reachability reachability
}

func (d *dispatcher) usesRemote() bool { return d.configured && !d.localOnly }

// job は、1つの依頼。
type job struct {
	title string
	class class
	// 送る中身のいちばん上ではなく、頼まれた場所で走らせる
	inPlace bool
	// 頼まれた場所から見た、走らせる場所。空なら、頼まれた場所
	directory string
	// 一緒に送るものと、受け取るもの。どちらも.gitignoreの対象のパス
	include, output []string

	place    place
	request  remotejob.Request
	snapshot *snapshot
	// includeを固めたファイル
	files string
	// このMacで走らせるときの処理
	local func(d *dispatcher) error
	// 書き換わったファイルの差分を反映する処理
	apply  func(patch []byte) error
	ticket ticket
	queued time.Time
	// 長く待っていることを出す
	notice *time.Timer
	// 通ったら、その中身を記録する検証
	stamps []string
}

// ConfigName は、共有の.gitに置く、別のMacの設定のファイルの名前。
const ConfigName = "scia-remote-test.conf"

// installedHome は、この入口が、agentのシェルで使うものとして共有の.gitに置かれたものなら、そのフォルダーを返す。
func installedHome() string {
	if self, err := os.Executable(); err == nil && filepath.Base(filepath.Dir(self)) == agentshim.HomeName {
		return filepath.Dir(self)
	}
	return ""
}

// sharedGit は、順番待ちと別のMacの設定を置いた、Sciaの共有の.gitを返す。頼む場所はSciaの外や、自分の.gitを持つ複製のこともあるので、今いる場所からは探さない。
func sharedGit(shell string) (string, error) {
	for _, home := range []string{installedHome(), shell} {
		if home == "" {
			continue
		}
		path := filepath.Join(filepath.Dir(home), ConfigName)
		if !exists(path) {
			return "", fmt.Errorf("error: 別のMacの設定が見つからないので、走らせません: %s", path)
		}
		return filepath.Dir(home), nil
	}
	data, err := tool.Output("git", "-C", tool.Root(), "rev-parse", "--path-format=absolute", "--git-common-dir")
	return strings.TrimSpace(string(data)), err
}
func newDispatcher(ctx context.Context) (*dispatcher, error) {
	shell, err := agentshim.LeaveShell()
	if err != nil {
		return nil, err
	}
	shared, err := sharedGit(shell)
	if err != nil {
		return nil, err
	}
	localOnly := os.Getenv("SCIA_REMOTE_TEST") == "local"
	if localOnly && shell != "" {
		return nil, errors.New("error: agentのシェルでは、SCIA_REMOTE_TEST=localでこのMacで走らせることはできません")
	}
	d := &dispatcher{ctx: ctx, stdout: os.Stdout, stderr: os.Stderr, shared: shared, slots: filepath.Join(shared, "scia-test-slots"), localOnly: localOnly}
	d.reachability = reachability{filepath.Join(d.slots, "remote-outage.json")}
	if err := os.MkdirAll(d.slots, 0755); err != nil {
		return nil, err
	}
	path := filepath.Join(shared, ConfigName)
	if d.configured = exists(path); d.configured {
		d.conf, err = loadConfig(path)
	}
	return d, err
}

// prepare は、頼まれたときの中身を記録し、別のMacへ送る依頼に書く。
func (d *dispatcher) prepare(j *job) error {
	var err error
	if j.snapshot, err = takeSnapshot(j.place, d.shared); err != nil {
		return err
	}
	r := &j.request
	r.Tree, r.Source, r.Foreign = j.snapshot.tree, j.snapshot.root, j.snapshot.foreign
	r.Branch, r.Commit = j.snapshot.branch, j.snapshot.commit
	r.Sims = d.conf.sims
	r.Queue = j.class == classFront
	r.Limit = longLimit
	if j.class == classShort {
		r.Limit = shortLimit
	}
	if !j.inPlace {
		return nil
	}
	r.Dir = j.snapshot.dir
	return j.snapshot.checkDirectory()
}

// prepareHere は、今いる場所からの依頼を用意する。rootは、送る範囲として渡されたフォルダー。
func (d *dispatcher) prepareHere(j *job, root string) error {
	var err error
	if j.place, err = newPlace(j.directory, root); err != nil {
		return err
	}
	if err := d.prepare(j); err != nil {
		return err
	}
	j.apply = func(patch []byte) error { return d.applyChanges(j, patch) }
	r := &j.request
	if r.Team, err = j.snapshot.developmentTeam(); err != nil {
		return err
	}
	environment, err := remotejob.Environment(j.snapshot.git)
	if err != nil {
		return err
	}
	// 依頼に書かれた値を優先する。
	r.Env = append(environment, r.Env...)
	r.Merged = remotejob.MergedOutput()
	if err := j.packFiles(d.ctx); err != nil {
		return err
	}
	if d.usesRemote() {
		d.worker, err = findWorker(d.ctx)
	}
	return err
}

// packFiles は、一緒に送るものを、頼まれたときの中身で固める。
func (j *job) packFiles(ctx context.Context) error {
	for _, paths := range []struct {
		from []string
		to   *[]string
	}{{j.include, &j.request.Include}, {j.output, &j.request.Output}} {
		for _, path := range paths.from {
			relative, err := j.snapshot.ignoredPath(path)
			if err != nil {
				return err
			}
			if !slices.ContainsFunc(*paths.to, func(given string) bool { return strings.EqualFold(given, relative) }) {
				*paths.to = append(*paths.to, relative)
			}
		}
	}
	if err := j.checkOutput(); err != nil {
		return err
	}
	if len(j.request.Include) == 0 {
		return nil
	}
	file, err := os.CreateTemp("", "scia-include-")
	if err != nil {
		return err
	}
	defer file.Close()
	j.files = file.Name()
	return remotejob.Archive(ctx, &limitedWriter{writer: file, left: packLimit}, j.snapshot.root, j.request.Include)
}

// checkOutput は、前のものと入れ替えると、受け取ったばかりのものまで消える指定を断る。
func (j *job) checkOutput() error {
	for _, path := range j.request.Output {
		if !j.snapshot.foreign && strings.EqualFold(path, incomingParent) {
			return fmt.Errorf("error: %sは、落ちた回の記録なども消えるので、丸ごとは受け取れません。その下の、受け取るものだけを渡してください", path)
		}
		for _, other := range j.request.Output {
			// Macのボリュームは、大文字と小文字を区別しないことがある。
			if strings.HasPrefix(strings.ToLower(path), strings.ToLower(other)+"/") {
				return fmt.Errorf("error: 受け取るものが重なっています: %sは%sの中にあります", path, other)
			}
		}
	}
	return nil
}

// close は、依頼のために作った一時ファイルを消す。
func (j *job) close() {
	if j.snapshot != nil {
		j.snapshot.close()
	}
	if j.files != "" {
		_ = os.Remove(j.files)
	}
}

// attemptOnce は、枠が空くのを待たずに1回だけ頼む。このMacでは走らせない。
func (d *dispatcher) attemptOnce(j *job) error {
	if !d.usesRemote() {
		return tool.ExitCode(remotejob.ExitBusy)
	}
	j.request.ID, j.request.NoWait = rand.Text(), true
	r, err := d.attempt(j, func() ([]string, error) { return []string{remotejob.SlotDevice}, nil })
	if err != nil {
		return err
	}
	switch r.outcome {
	case busy:
		fmt.Fprintln(d.stderr, "別のMacの枠はすべてふさがっています")
		return tool.ExitCode(remotejob.ExitBusy)
	case refused:
		fmt.Fprintln(d.stderr, r.reason)
		return tool.ExitCode(remotejob.ExitBusy)
	case unreachable:
		fmt.Fprintf(d.stderr, "別のMacに届きません: %s\n", r.reason)
		return tool.ExitCode(remotejob.ExitUnreachable)
	}
	return d.finish(j, r)
}

// submit は、順番を待って別のMacで走らせる。このMacの枠で走らせるのは、別のMacに届かないか、別のMacが依頼を受けないときだけ。
func (d *dispatcher) submit(j *job) error {
	q := queue{filepath.Join(d.slots, "waiting")}
	t, err := q.join(d.ctx, j.class, !j.request.Device)
	if err != nil {
		return err
	}
	defer t.leave()
	j.ticket, j.queued = t, time.Now()
	j.notice = time.AfterFunc(10*time.Second, func() { fmt.Fprintf(d.stderr, "%s は、枠が空くのを待っています\n", j.title) })
	defer j.notice.Stop()
	allowed := func() ([]string, error) {
		if err := t.hold(); err != nil {
			return nil, err
		}
		tickets, err := q.waiting()
		return t.slots(tickets), err
	}
	p := d.newPlan()
	for {
		slots, err := allowed()
		if err != nil {
			return err
		}
		if d.usesRemote() && len(slots) > 0 && !time.Now().Before(p.next) {
			r, err := d.try(j, allowed)
			if err != nil {
				return err
			}
			if r.outcome == finished {
				return d.finish(j, r)
			}
			if err := d.postpone(&p, r); err != nil {
				return err
			}
			continue
		}
		if p.here && slices.Contains(slots, remotejob.SlotDevice) {
			if started, err := d.tryLocally(j, p.reason); started || err != nil {
				return err
			}
		}
		timer := time.NewTimer(200 * time.Millisecond)
		select {
		case <-d.ctx.Done():
			timer.Stop()
			return context.Cause(d.ctx)
		case <-timer.C:
		}
	}
}

// plan は、待っている依頼を、次にどこで走らせようとするか。
type plan struct {
	// 次に別のMacを試す時刻
	next time.Time
	// それまでの間に、このMacの枠が空いたら、そこで走らせてよい
	here bool
	// このMacで走らせる理由
	reason string
	// 別のMacにつながるのを待っていることを、もう出した
	announced bool
}

func (d *dispatcher) newPlan() plan {
	p := plan{next: time.Now(), here: !d.usesRemote()}
	if o := d.reachability.outage(); o.gaveUp(o.Last) && time.Since(o.Last) < retryInterval {
		p.giveUp(o)
	}
	return p
}

// giveUp は、別のMacにしばらく届いていないので、このMacで走らせることにする。
func (p *plan) giveUp(o outage) {
	p.next, p.here, p.reason = o.Last.Add(retryInterval), true, "別のMacに届かない"
}

// postpone は、別のMacで走らせられなかった依頼を、次にどこで走らせようとするかを決める。
func (d *dispatcher) postpone(p *plan, r result) error {
	switch r.outcome {
	case refused:
		p.next, p.here, p.reason = time.Now().Add(retryInterval), true, r.reason
	case unreachable:
		o, err := d.reachability.failed(time.Now())
		if err != nil {
			return err
		}
		if o.gaveUp(o.Last) {
			p.giveUp(o)
			return nil
		}
		p.next, p.here, p.reason = o.Last.Add(2*time.Second), false, ""
		if !p.announced {
			fmt.Fprintf(d.stderr, "別のMacにつながるのを待ちます: %s\n", r.reason)
			p.announced = true
		}
	}
	return nil
}

// try は、別のMacに1回頼む。走っている途中で切れた回は、次に頼むときに止める。
func (d *dispatcher) try(j *job, allowed func() ([]string, error)) (result, error) {
	previous := j.request.ID
	j.request.ID = rand.Text()
	r, err := d.attempt(j, allowed)
	if err != nil || r.outcome != unreachable {
		return r, err
	}
	if r.accepted {
		fmt.Fprintf(d.stderr, "走らせている間に、別のMacとの接続が切れました: %s\n", r.reason)
		j.request.Supersedes = j.request.ID
	} else {
		j.request.ID = previous
	}
	return r, nil
}

// accepted は、別のMacの枠が取れたときに、次の依頼に番を譲る。
func (d *dispatcher) accepted(j *job, event remotejob.Event) error {
	place := event.Slot
	if event.Sim != "" {
		place += "、" + event.Sim
	}
	fmt.Fprintf(d.stderr, "%s を別のMac（%s）で走らせます\n", j.title, place)
	if j.queued.IsZero() {
		return steptime.Append(os.Getenv("SCIA_STEP_LOG"), "place\tremote "+d.conf.host+"\n")
	}
	j.notice.Stop()
	if err := j.ticket.leave(); err != nil {
		return err
	}
	if err := steptime.Append(os.Getenv("SCIA_STEP_LOG"), "place\tremote "+d.conf.host+"\n"); err != nil {
		return err
	}
	return steptime.Record("wait-slot", j.queued.Unix(), 0, time.Now().Unix())
}

// finish は、別のMacで走り終えた回の結果を手元に反映する。
func (d *dispatcher) finish(j *job, r result) error {
	if d.ctx.Err() != nil {
		return context.Cause(d.ctx)
	}
	if r.results {
		_ = d.conf.fetchFailed(j.snapshot.root, j.request.ID)
	}
	if r.code != 0 {
		if r.changed > 0 {
			fmt.Fprintf(d.stderr, "失敗したので、別のMacで書き換わったファイル（%d件）は受け取っていません\n", r.changed)
		}
		if j.request.ReusesBuild {
			fmt.Fprintln(d.stderr, "前の依頼のビルドは使えません。ビルドとテストは、remote -- sh -c '<ビルド> && <テスト>'の形で1つの依頼にしてください")
		}
		return tool.ExitCode(r.code)
	}
	for _, kind := range j.stamps {
		if err := checkstamp.Run([]string{"record-remote", kind, j.snapshot.tree}); err != nil {
			return err
		}
	}
	if j.request.KeepApp {
		_ = d.conf.fetchChecked(j.snapshot.root, j.request.ID)
	}
	if r.changed > 0 {
		if err := j.apply(r.patch); err != nil {
			return err
		}
		fmt.Fprintf(d.stderr, "別のMacで書き換わったファイル（%d件）を反映しました\n", r.changed)
	}
	for _, path := range j.request.Output {
		if !slices.Contains(r.output, path) {
			return fmt.Errorf("error: 受け取るものが作られていません: %s", path)
		}
	}
	return nil
}

// applyChanges は、別のMacで書き換わったファイルを、手元の同じファイルに反映する。
func (d *dispatcher) applyChanges(j *job, patch []byte) error {
	cmd := exec.Command("git", "apply", "--whitespace=nowarn", "-")
	cmd.Dir = j.snapshot.root
	cmd.Stdin = bytes.NewReader(patch)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		path := filepath.Join(d.slots, "changes-"+j.request.ID+".patch")
		if err := os.WriteFile(path, patch, 0644); err != nil {
			return err
		}
		return fmt.Errorf("%serror: 送ったあとに同じファイルが変わっていて、別のMacで書き換わったファイルを反映できません。差分は%sにあります", stderr.String(), path)
	}
	return nil
}

func longJob(target string, class class) *job {
	j := &job{title: "make " + target, class: class, stamps: []string{target}}
	if target == "check-test" {
		j.stamps = []string{"check", "test"}
	}
	// 環境変数のONLYで一部しか走らせていない回を、全部が通ったものとして記録しない。
	j.request = remotejob.Request{
		Command: []string{"make", target + "-here", "SIM=" + remotejob.SimArgument, "ONLY="},
		Report:  remotejob.ReportSummary, Step: target, Device: true, KeepApp: true,
	}
	return j
}

// coreJob は、SciaCoreのテストだけを走らせる。
func coreJob(filters []string) *job {
	var quoted []string
	for _, filter := range filters {
		// 1つの正規表現につなぐと、(?i)のような指定がほかの--filterにも効くので、別々に渡す。
		quoted = append(quoted, "--filter", quote(filter))
	}
	arguments := strings.Join(quoted, " ")
	j := &job{title: "SciaCoreのテスト", class: classShort}
	j.local = func(d *dispatcher) error { return d.testCoreLocally(j) }
	// makeは変数の値の$を展開する。
	j.request = remotejob.Request{
		Command: []string{"make", "test-core-here", "CORE_TEST_ARGS=" + strings.ReplaceAll(arguments, "$", "$$")},
		Report:  remotejob.ReportCore, Step: coreTarget,
	}
	return j
}
func parseFilters(args []string) ([]string, error) {
	var filters []string
	flags := flag.NewFlagSet(coreTarget, flag.ContinueOnError)
	flags.SetOutput(io.Discard)
	flags.Func("filter", "", func(value string) error {
		filters = append(filters, value)
		return nil
	})
	if err := flags.Parse(args); err != nil {
		return nil, fmt.Errorf("error: %w\n%s", err, usage)
	}
	if flags.NArg() > 0 {
		return nil, fmt.Errorf("error: テストの名前は--filterで渡してください: %s\n%s", flags.Arg(0), usage)
	}
	return filters, nil
}

var assignment = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)

// commandJob は、渡されたコマンドを、別のMacの同じ場所で走らせる。
func (d *dispatcher) commandJob(words []string) (*job, error) {
	title := []rune(strings.Join(strings.Fields(strings.Join(words, " ")), " "))
	if len(title) > 80 {
		title = append(title[:80], '…')
	}
	j := &job{title: string(title), class: classShort, inPlace: true}
	j.local = func(d *dispatcher) error { return d.runLocally(j, os.Stdout, os.Stderr) }
	for len(words) > 0 && assignment.MatchString(words[0]) {
		j.request.Env = append(j.request.Env, words[0])
		words = words[1:]
	}
	if len(words) == 0 {
		return nil, fmt.Errorf("error: 走らせるコマンドを--のあとに渡してください\n%s", usage)
	}
	if words[0] == "swift" {
		var arguments []string
		j.directory, arguments = buildcommand.PackagePath(words[1:])
		words = append([]string{"swift"}, arguments...)
	}
	// 作業コピーに残っているのは、ほかの場所からの依頼のビルドかもしれない。
	if skip := slices.Index(words, "--skip-build"); skip > 0 && words[0] == "swift" {
		fmt.Fprintln(d.stderr, "前の依頼のビルドは使えないので、--skip-buildを外して走らせます")
		words = slices.Delete(slices.Clone(words), skip, skip+1)
	}
	for _, word := range words {
		j.request.ReusesBuild = j.request.ReusesBuild || strings.Contains(word, "--skip-build") || strings.Contains(word, "test-without-building")
	}
	j.request.Command = words
	if words[0] == "make" {
		m := buildcommand.ParseMake(words[1:])
		for _, name := range m.Goals {
			for _, path := range buildcommand.GoalNamed(name).Output {
				j.output = append(j.output, filepath.Join(m.Directory, path))
			}
		}
	}
	return j, nil
}

// runCommand は、commandJobの依頼を、短いものとして順番に並べて走らせる。rootは、送る範囲として渡されたフォルダー。
func (d *dispatcher) runCommand(j *job, root string) error {
	defer j.close()
	if err := d.prepareHere(j, root); err != nil {
		return err
	}
	if !d.configured {
		return j.local(d)
	}
	return d.submit(j)
}

// makeMode は、agentのシェルで打たれたmakeを、ターゲットごとに決めた場所で走らせる。
func (d *dispatcher) makeMode(args []string) error {
	m := buildcommand.ParseMake(args)
	if m.Directory != "" {
		if err := os.Chdir(m.Directory); err != nil {
			return err
		}
	}
	if name, instead := m.Internal(); name != "" {
		return fmt.Errorf("error: make %sは、ほかのターゲットや入口が走らせるものなので、直接は走らせません。make %sを使ってください", name, instead)
	}
	for _, part := range m.Parts() {
		if err := d.runMake(part); err != nil {
			return err
		}
	}
	return nil
}
func (d *dispatcher) runMake(m buildcommand.Make) error {
	switch m.Place() {
	case buildcommand.Remote:
		j, err := d.commandJob(append([]string{"make"}, m.Arguments()...))
		if err != nil {
			return err
		}
		j.title = strings.Join(append([]string{"make"}, m.Goals...), " ")
		return d.runCommand(j, "")
	case buildcommand.Dispatched:
		if m.Goals[0] != "check" && m.Value("SIM")+m.Value("ONLY") != "" {
			break
		}
		// 全部を走らせる検証は、いつも同じ形で走らせる。渡しても効かない変数を、効いたように見せない。
		for _, variable := range m.Variables {
			if _, value, _ := strings.Cut(variable, "="); value != "" {
				return fmt.Errorf("error: make %sでは、この変数は使えません: %s", m.Goals[0], variable)
			}
		}
		return d.dispatchMode(m.Goals)
	}
	return d.run("make", m.Arguments()...)
}
func (d *dispatcher) remoteMode(args []string) error {
	root := ""
	var j *job
	var err error
	switch args[0] {
	case "check", "test", "check-test":
		if len(args) > 1 {
			return fmt.Errorf("error: %sは絞り込めません: %s\n%s", args[0], strings.Join(args[1:], " "), usage)
		}
		j = longJob(args[0], classLong)
		defer j.close()
		if err := d.prepareHere(j, ""); err != nil {
			return err
		}
		return d.attemptOnce(j)
	case coreTarget:
		filters, err := parseFilters(args[1:])
		if err != nil {
			return err
		}
		j = coreJob(filters)
	default:
		var include, output []string
		flags := flag.NewFlagSet("remote", flag.ContinueOnError)
		flags.SetOutput(io.Discard)
		flags.StringVar(&root, "root", "", "")
		add := func(paths *[]string) func(string) error {
			return func(path string) error {
				*paths = append(*paths, path)
				return nil
			}
		}
		flags.Func("include", "", add(&include))
		flags.Func("output", "", add(&output))
		end := slices.Index(args, "--")
		if end < 0 {
			return errors.New(usage)
		}
		if err := flags.Parse(args[:end]); err != nil || flags.NArg() > 0 {
			return errors.New(usage)
		}
		if j, err = d.commandJob(args[end+1:]); err != nil {
			return err
		}
		j.include, j.output = include, append(j.output, output...)
	}
	return d.runCommand(j, root)
}
func (d *dispatcher) dispatchMode(args []string) error {
	target, sim, only, class := args[0], "", "", classLong
	if len(args) > 1 {
		sim = args[1]
	}
	if len(args) > 2 {
		only = args[2]
	}
	if len(args) > 3 {
		class = classFront
	}
	switch target {
	case "check", "test", "check-test":
	default:
		return fmt.Errorf("error: 走らせられないターゲットです: %s\n%s", target, usage)
	}
	if target != "test" {
		if err := d.run("make", "--no-print-directory", "check-settings-compat"); err != nil {
			return err
		}
	}
	if sim+only != "" {
		return d.run("make", "--no-print-directory", target+"-here", "SIM="+sim, "ONLY="+only)
	}
	if !d.configured {
		return d.checkLocally(target)
	}
	j := longJob(target, class)
	defer j.close()
	if err := d.prepareHere(j, ""); err != nil {
		return err
	}
	j.local = func(d *dispatcher) error { return d.checkLocally(target) }
	return d.submit(j)
}

// silent は、errの理由を、終了コードを返したコマンドがもう出しているかを返す。ほかのエラーに包んだものは、まだ出していない。
func silent(err error) bool {
	switch err.(type) {
	case nil, tool.ExitCode, *exec.ExitError:
		return true
	}
	return false
}

func Run(args []string) error {
	if len(args) < 2 {
		return errors.New(usage)
	}
	if args[0] == localrun.Mode {
		return localrun.Watch(args[1:])
	}
	ctx, stop := tool.SignalContext(context.Background())
	defer stop()
	d, err := newDispatcher(ctx)
	if err != nil {
		return err
	}
	switch args[0] {
	case "remote":
		err = d.remoteMode(args[1:])
	case "dispatch":
		err = d.dispatchMode(args[1:])
	case "make":
		err = d.makeMode(args[1:])
	case "serve":
		err = d.serve(args[1:])
	default:
		err = errors.New(usage)
	}
	if !silent(err) {
		fmt.Fprintln(os.Stderr, err)
		return tool.ExitCode(1)
	}
	return err
}
