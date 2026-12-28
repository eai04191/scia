package testdispatch

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/agentshim"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/sim"
	"scia.tools/internal/simdevices"
	"scia.tools/internal/tool"
	"slices"
	"strings"
)

// runRouted は、手元の端末を使うコマンドを手元で走らせ、その中のxcodebuildのコンパイルだけを別のMacで走らせる。
// makeのターゲットの中のコンパイルには、どれも頼まれたときの中身を送る。通った中身を記録するターゲットで、途中の編集を混ぜないため。ほかのコマンドの中では、コンパイルのたびに、そのときの中身を送る。
func (d *dispatcher) runRouted(words []string, root string, include []string) error {
	// 入れ子で呼ばれたときに外の回の場所が残っていると、本物を呼んだつもりのxcodebuildが、この入口に戻り続ける。
	if _, _, err := leaveRoute(); err != nil {
		return err
	}
	// フルパスやxcrunでの呼び出しは、PATHの先頭に置くものを通らない。
	if name, args := buildcommand.Resolve(filepath.Base(words[0]), words[1:]); name == "xcodebuild" {
		words = append([]string{name}, args...)
	}
	if !d.usesRemote() {
		return d.run(words[0], words[1:]...)
	}
	route := remotejob.Route{Home: filepath.Join(d.shared, agentshim.HomeName), Root: root, Include: include}
	if words[0] == "make" {
		j := &job{inPlace: true, include: include}
		defer j.close()
		if err := d.prepareHere(j, root); err != nil {
			return err
		}
		s := j.snapshot
		route.Root, route.Include = s.root, j.request.Include
		route.Contents = &remotejob.Contents{Requested: j.requested, Tree: s.tree, Branch: s.branch, Commit: s.commit, Foreign: s.foreign, Temporary: s.temporary, Files: j.files}
		// 差し替えたmakeは、ここに戻ってくる。中のmakeも、本物のパスで呼ばれると本物が走る。
		path, err := exec.LookPath("make")
		if err != nil {
			return err
		}
		words = append([]string{path}, words[1:]...)
	}
	var err error
	if route.Directory, err = os.MkdirTemp("", "scia-xcodebuild-"); err != nil {
		return err
	}
	defer os.RemoveAll(route.Directory)
	if err := enterRoute(route); err != nil {
		return err
	}
	return d.run(words[0], words[1:]...)
}

// enterRoute は、続けて走らせるコマンドの中のxcodebuildに、routeを受け取らせる。
func enterRoute(route remotejob.Route) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	// 順番待ちのチケットが生きているかは、プロセスのコマンドにtest-dispatchを含むかで見るので、入口の名前で起動する。
	script := "#!/bin/sh\nexec " + quote(self) + " xcodebuild \"$@\"\n"
	if err := os.WriteFile(filepath.Join(route.Directory, "xcodebuild"), []byte(script), 0755); err != nil {
		return err
	}
	value, err := json.Marshal(route)
	if err != nil {
		return err
	}
	// xcodebuildのほかのビルドは、agentのシェルと同じコマンドで止めるか、別のMacへ回す。走らせるコマンド自身がxcodebuildのこともある。
	path := strings.Join([]string{route.Directory, filepath.Join(route.Home, agentshim.CommandsName), os.Getenv("PATH")}, string(filepath.ListSeparator))
	for name, value := range map[string]string{"PATH": path, remotejob.RouteVariable: string(value)} {
		if err := os.Setenv(name, value); err != nil {
			return err
		}
	}
	return nil
}

// leaveRoute は、runRoutedが走らせているコマンドの中で起動されていれば、渡されたものを返し、runRoutedが足したものを環境変数から外す。
func leaveRoute() (route remotejob.Route, found bool, err error) {
	route, found, err = remotejob.CurrentRoute()
	if err != nil || !found {
		return route, false, err
	}
	if err := os.Unsetenv(remotejob.RouteVariable); err != nil {
		return route, false, err
	}
	paths := slices.DeleteFunc(filepath.SplitList(os.Getenv("PATH")), func(path string) bool { return path == route.Directory })
	return route, true, os.Setenv("PATH", strings.Join(paths, string(filepath.ListSeparator)))
}

// isSimulator は、名前がnameのシミュレーターがあるかを返す。
func isSimulator(name string) bool {
	_, err := sim.Destination(name)
	return err == nil
}

// routedBuild は、runRoutedが走らせているコマンドの中で呼ばれたxcodebuild。コンパイルは別のMacで走らせて結果を受け取り、テストは手元で走らせる。
func (d *dispatcher) routedBuild(route remotejob.Route, args []string) error {
	x := buildcommand.ParseXcodebuild(args)
	if action := x.Unroutable(); action != "" {
		return fmt.Errorf("error: コンパイルだけを別のMacで走らせることのできないアクションです。remoteで頼んでください: %s", action)
	}
	if err := checkProject(x); err != nil {
		return err
	}
	if x.Platform == "" && x.Device != "" {
		platform, err := simulatorPlatform(x.Device)
		if err != nil {
			return err
		}
		x.Platform = platform
	}
	j := &job{title: "xcodebuild " + strings.Join(x.Actions, " "), class: classShort, inPlace: true, routed: true}
	defer j.close()
	if err := d.prepareRouted(j, route); err != nil {
		return err
	}
	if err := d.checkSent(j, append([]string{"xcodebuild"}, args...)); err != nil {
		return err
	}
	j.request.Command = append([]string{"xcodebuild"}, x.RemoteArguments()...)
	if !j.snapshot.foreign {
		// Scia.xcodeprojとApp/Info.plistは、.gitignoreの対象なので送られない。
		j.request.Command = append([]string{"/bin/sh", "-c", `make -C "$0" --no-print-directory generate > /dev/null && exec "$@"`, j.snapshot.root}, j.request.Command...)
	}
	if _, err := j.snapshot.ignoredPath(filepath.Join(x.DerivedData, "Build")); x.DerivedData == "" || err != nil {
		return errors.New("error: 別のMacのビルドの結果を受け取る場所を、-derivedDataPath DerivedDataのように、送る範囲の中の.gitignoreの対象のパスで渡してください")
	}
	j.output, j.products = x.Files()
	j.request.Tests = x.BuildsTests()
	j.local = func(d *dispatcher) error {
		if err := route.CompileHere(); err != nil {
			return err
		}
		return d.run("xcodebuild", x.BuildArguments()...)
	}
	if err := d.runCommand(j, ""); err != nil || !x.Has("test") {
		return err
	}
	return tool.Exec("xcodebuild", x.TestArguments()...)
}

// checkProject は、手元で走らせるテストのプロジェクトが手元にあるかを、別のMacでビルドする前に確かめる。Scia.xcodeprojは、別のMacでは作るが、手元に返さない。
func checkProject(x buildcommand.Xcodebuild) error {
	project, how := x.Project, ""
	if project == "" && buildcommand.IsScia(".") {
		project = "Scia.xcodeproj"
	}
	if project == "" || !x.Has("test") || exists(project) {
		return nil
	}
	if filepath.Base(project) == "Scia.xcodeproj" {
		how = "。make generateで作ってから打ってください"
	}
	return fmt.Errorf("error: テストはこのMacで走らせるので、プロジェクトがこのMacにも要ります: %s%s", project, how)
}

// checkSent は、xcodebuildの引数に書かれたプロジェクトとファイルを、送るかを確かめる。
func (d *dispatcher) checkSent(j *job, command []string) error {
	included := slices.Clone(j.include)
	for _, path := range j.request.Include {
		included = append(included, filepath.Join(j.snapshot.root, path))
	}
	path := agentshim.Unsent(command, j.snapshot.cwd, j.snapshot.root, included)
	if path == "" {
		return nil
	}
	prefix, routed, err := agentshim.Route(filepath.Join(d.shared, agentshim.HomeName, agentshim.EntryName), command, j.snapshot.cwd)
	if err != nil {
		return err
	}
	return fmt.Errorf("error: 別のMacへ送る範囲にないので使えません: %s\n次のように打つと、別のMacで走ります。\n  %s %s", path, prefix, agentshim.Words(routed))
}

// prepareRouted は、runRoutedから渡された中身か、今の中身を送る依頼を用意する。
func (d *dispatcher) prepareRouted(j *job, route remotejob.Route) error {
	var err error
	if j.place, err = newPlace("", route.Root); err != nil {
		return err
	}
	c := route.Contents
	if c == nil {
		j.include = route.Include
		return d.prepare(j)
	}
	j.snapshot = &snapshot{place: j.place, temporary: c.Temporary, shared: d.shared, tree: c.Tree, branch: c.Branch, commit: c.Commit, foreign: c.Foreign}
	j.requested, j.files, j.given, j.request.Include = c.Requested, c.Files, true, route.Include
	j.snapshot.dir, err = filepath.Rel(j.snapshot.root, j.snapshot.cwd)
	return err
}

// simulatorPlatform は、識別子か名前がdeviceの端末がシミュレーターなら、その種類を返す。
func simulatorPlatform(device string) (string, error) {
	data, err := tool.Output("xcrun", "simctl", "list", "devices", "-j")
	if err != nil {
		return "", err
	}
	devices, err := simdevices.Read(data)
	if err != nil {
		return "", err
	}
	for _, d := range devices {
		if d.UDID == device || d.Name == device {
			system, _, _ := strings.Cut(strings.TrimPrefix(d.Runtime, "com.apple.CoreSimulator.SimRuntime."), "-")
			return system + " Simulator", nil
		}
	}
	return "", fmt.Errorf("error: シミュレーターが見つかりません: %s", device)
}
