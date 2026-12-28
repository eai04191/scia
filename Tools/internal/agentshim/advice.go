package agentshim

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/buildcommand"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/shelltext"
	"slices"
	"strings"
)

// Explanation は、コンパイルするコマンドを止めた理由と、代わりに打つものを返す。
func Explanation(command, how string) string {
	return fmt.Sprintf("error: このMacではビルドとテストを走らせないので止めました: %s\n%s\n", command, how)
}

// Route は、directoryで打たれたコマンドを、別のMacで走る打ち方にする。前に付けるものと、続けて打つコマンドを返す。打ち方を変えても走らないコマンドでは、理由をエラーで返す。
func Route(entry string, command []string, directory string) (prefix string, routed []string, err error) {
	if testsOnly(command) {
		prefix, err = prefixAt(entry, command, directory)
		return prefix, command, err
	}
	command, place := atProject(command, directory)
	if prefix, err = prefixAt(entry, command, place); err != nil {
		return "", nil, err
	}
	if place != directory {
		prefix = Words([]string{"cd", place}) + " && " + prefix
	}
	return prefix, receivable(command, place), nil
}

// prefixAt は、directoryで打つコマンドの前に付けると、別のMacで走るようになる文面を返す。
func prefixAt(entry string, command []string, directory string) (string, error) {
	var sent sending
	if !testsOnly(command) {
		var err error
		if sent, err = scope(command, directory); err != nil {
			return "", err
		}
	}
	words := []string{entry, "remote"}
	if routes(command) {
		words[1] = "remote-build"
	}
	if sent.root != "" {
		words = append(words, "--root", sent.root)
	}
	for _, path := range sent.include {
		words = append(words, "--include", path)
	}
	prefix := Words(append(words, "--"))
	if sent.start != "" {
		prefix = Words([]string{"cd", sent.start}) + " && " + prefix
	}
	return prefix, nil
}

var (
	// 値に、書き出し先を渡すxcodebuildのオプション
	outputOptions = []string{"-archivePath", "-clonedSourcePackagesDirPath", "-derivedDataPath", "-exportPath", "-packageCachePath", "-resultBundlePath", "-resultStreamPath", "-testProductsPath"}
	// 値に、読む場所を渡すxcodebuildのオプション
	inputOptions = []string{"-exportOptionsPlist", "-project", "-workspace", "-xcconfig", "-xctestrun"}
)

// atProject は、打った場所と一緒には送れないフォルダーにあるプロジェクトをビルドするxcodebuildを、そのフォルダーで打つ形にして返す。
func atProject(command []string, directory string) ([]string, string) {
	project := projectOf(command, directory)
	folders := resolved([]string{directory, filepath.Dir(project)})
	if project == "" || len(folders) < 2 || folders[0] == folders[1] {
		return command, directory
	}
	repository := repositoryOf(folders[1])
	if repository == repositoryOf(folders[0]) && (repository != "" || sendable(commonFolder(folders))) {
		return command, directory
	}
	moved := slices.Clone(command)
	for i := 1; i < len(moved); i++ {
		if slices.Contains(inputOptions, moved[i-1]) || slices.Contains(outputOptions, moved[i-1]) {
			moved[i] = absolute(moved[i], directory)
		}
		if moved[i] == project {
			moved[i] = filepath.Base(project)
		}
	}
	return moved, folders[1]
}

// sendable は、gitの外にあるfolderを、--rootで渡して送れるかを返す。ほかのリポジトリが入っていると送れない。いちばん上だけを見る。
func sendable(folder string) bool {
	nested, _ := filepath.Glob(filepath.Join(folder, "*", ".git"))
	return CheckRoot(folder) == nil && len(nested) == 0
}

// projectScope は、baseで打つxcodebuildに要るものを、別のMacへ送る範囲を決める。
func projectScope(command []string, base string) (sent sending, err error) {
	folders := []string{base}
	if project := projectOf(command, base); project != "" {
		folders = append(folders, resolved([]string{filepath.Dir(project)})...)
	}
	repository := repositoryOf(folders[len(folders)-1])
	if repository == "" {
		if sent.root, err = folderWith(folders); err != nil {
			return sent, err
		}
	}
	for _, path := range inputsOf(command, base) {
		if OnlyOnThisMac(path, repository+sent.root) {
			return sent, scattered(base, path)
		}
		if ignored(path, repository) {
			if inside, err := filepath.Rel(base, path); err == nil && filepath.IsLocal(inside) {
				path = inside
			}
			sent.include = append(sent.include, path)
		}
	}
	return sent, nil
}

// inputsOf は、xcodebuildの引数に書かれたプロジェクトとファイルのうち、今あるものを返す。
func inputsOf(command []string, directory string) []string {
	project := projectOf(command, directory)
	var found []string
	for i := 1; i < len(command); i++ {
		value := command[i]
		if name, setting, assigned := strings.Cut(value, "="); assigned && !strings.HasPrefix(name, "-") {
			value = setting
		}
		path := absolute(value, directory)
		if info, err := os.Stat(path); err == nil && (info.Mode().IsRegular() || path == project) && !slices.Contains(outputOptions, command[i-1]) {
			found = append(found, path)
		}
	}
	return found
}

// ignored は、pathが、gitの作業ツリーrepositoryの中の、.gitignoreの対象かを返す。Scia.xcodeprojは対象だが、別のMacで作るので数えない。
func ignored(path, repository string) bool {
	generated := filepath.Base(path) == "Scia.xcodeproj" && buildcommand.IsScia(filepath.Dir(path))
	return repository != "" && !generated && contains(repository, path) && repositoryOf(path) == ""
}

// Unsent は、directoryで走らせるxcodebuildの引数に書かれたもののうち、送る範囲rootの中にも、足して送るincludedの中にもないものを返す。
func Unsent(command []string, directory, root string, included []string) string {
	repository := repositoryOf(directory)
	if repository != root {
		repository = ""
	}
	for _, path := range inputsOf(command, directory) {
		given := slices.ContainsFunc(included, func(folder string) bool { return contains(folder, path) })
		if OnlyOnThisMac(path, root) || !given && ignored(path, repository) {
			return path
		}
	}
	return ""
}

// projectOf は、xcodebuildに渡されたプロジェクトかワークスペースの場所を返す。渡されていなければ空を返す。
func projectOf(command []string, directory string) string {
	if command[0] != "xcodebuild" {
		return ""
	}
	project := buildcommand.ParseXcodebuild(command[1:]).Project
	if project == "" {
		return ""
	}
	return absolute(project, directory)
}
func absolute(path, directory string) string {
	if filepath.IsAbs(path) {
		return filepath.Clean(path)
	}
	return filepath.Join(directory, path)
}

// routes は、コンパイルだけを別のMacで走らせ、できたものを受け取って、残りを手元で走らせるコマンドかを返す。
func routes(command []string) bool {
	return command[0] == "xcodebuild" && buildcommand.ParseXcodebuild(command[1:]).Unroutable() == ""
}

// testsOnly は、ビルド済みのテストを走らせるだけのxcodebuildかを返す。入口は、何も送らずに手元で走らせる。
func testsOnly(command []string) bool {
	return command[0] == "xcodebuild" && buildcommand.ParseXcodebuild(command[1:]).TestsOnly()
}

// Received は、Routeの形で頼んだとき、コマンドが作るものをどう使うかを返す。
func Received(command []string) string {
	if routes(command) {
		return "コンパイルだけが別のMacで走り、テストは手元で走ります。できたものは、-derivedDataPathで渡した場所に届きます。渡せるのは、DerivedData/<名前>のような、.gitignoreの対象の場所です。"
	}
	return strings.TrimSpace(Unreceived(command) + "\n前に頼んだビルドの結果は残っていないことがあるので、ビルドとその結果を使うコマンドは、remote -- sh -c '<1つ目> && <2つ目>'の形で1つにまとめます。")
}

// receivable は、xcodebuildの-derivedDataPathを、できたものを受け取れる場所に変えた、directoryで打つコマンドを返す。
func receivable(command []string, directory string) []string {
	if !routes(command) {
		return command
	}
	given := buildcommand.ParseXcodebuild(command[1:]).DerivedData
	if given != "" && receives(given, directory) {
		return command
	}
	folder := "DerivedData"
	if name := filepath.Base(given); given != "" && name != folder {
		folder = filepath.Join(folder, name)
	}
	if i := slices.Index(command, "-derivedDataPath"); i > 0 && given != "" {
		return slices.Concat(command[:i+1], []string{folder}, command[i+2:])
	}
	return slices.Concat(command[:1], []string{"-derivedDataPath", folder}, command[1:])
}

// receives は、別のMacで作ったものを、pathに受け取れるかを返す。
func receives(path, directory string) bool {
	absolute := absolute(path, directory)
	repository, err := git(directory, "rev-parse", "--show-toplevel").Output()
	if err != nil {
		// gitの外では、送る範囲から除くのは決まった名前のものだけ。
		relative, err := filepath.Rel(directory, absolute)
		return err == nil && filepath.IsLocal(relative) && slices.ContainsFunc(strings.Split(relative, "/"), func(name string) bool {
			return slices.Contains(remotejob.IgnoredOutputs, name+"/")
		})
	}
	return contains(strings.TrimSpace(string(repository)), absolute) && git(directory, "check-ignore", "-q", filepath.Join(absolute, "Build")).Run() == nil
}

// Makes は、commandを走らせると呼ばれるmakeを返す。sh -cや、走らせるシェルスクリプトの中も読む。
func Makes(command []string) []buildcommand.Make {
	var found []buildcommand.Make
	for _, words := range started(command) {
		if words[0] == "make" {
			found = append(found, buildcommand.ParseMake(words[1:]))
		}
	}
	return found
}

// started は、commandと、その中で走るコマンドを返す。
func started(command []string) [][]string {
	var found [][]string
	for _, c := range shelltext.CommandsWithScripts(Words(command), ".") {
		name, args := buildcommand.Resolve(c.Name(), c.Words[1:])
		found = append(found, append([]string{name}, args...))
	}
	return found
}

// Unreceived は、remoteで頼んだコマンドが作るもののうち、頼まなければ手元に届かないものがあれば、受け取り方を返す。
func Unreceived(command []string) string {
	if command[0] == "swift" && len(command) > 1 && command[1] == "build" {
		path, args := buildcommand.PackagePath(command[1:])
		configuration := "debug"
		if slices.Contains(args, "release") {
			configuration = "release"
		}
		return "ビルドしたもの（.build）は、手元に届きません。手元で使うものは、--の前に--output " + filepath.Join(path, ".build", configuration, "<名前>") + "を足すと受け取ります。"
	}
	for _, words := range started(command) {
		if routes(words) && buildcommand.Compiles(words[0], words[1:]) {
			return "ビルドしたものは、手元に届きません。手元で使うものは、remoteの代わりにremote-buildで頼むと、-derivedDataPathで渡した場所に届きます。"
		}
	}
	if command[0] == "make" {
		return ""
	}
	for _, m := range Makes(command) {
		if _, products := m.Files(); len(products) > 0 {
			return "アプリは手元に届きません。make " + strings.Join(m.Goals, " ") + "を、ほかのコマンドの中に入れずに打つと届きます。"
		}
	}
	return ""
}

// sending は、別のMacに頼むときに送る範囲。
type sending struct {
	// 頼む前に移る場所。打った場所から頼めるなら空
	start string
	// --rootで渡すフォルダー。gitの作業ツリーの全体を送るなら空
	root string
	// --includeで渡すもの
	include []string
}

// scope は、directoryで打つコマンドを、別のMacに頼むときに送る範囲を決める。
func scope(command []string, directory string) (sent sending, err error) {
	base, err := filepath.EvalSymlinks(startOf(command, directory))
	if err != nil {
		// 文面から読んだ場所は、変数が展開されていないことがある。
		return sent, nil
	}
	if command[0] == "xcodebuild" {
		return projectScope(command, base)
	}
	read := reads(command, base)
	repository := repositoryOf(read[0])
	for _, path := range read[1:] {
		if repositoryOf(path) != repository {
			return sent, scattered(read[0], path)
		}
	}
	if repository == "" {
		if sent.root, err = folderWith(read); err != nil {
			return sent, err
		}
	}
	if !contains(repository+sent.root, base) {
		sent.start = repository + sent.root
	}
	return sent, nil
}

// folderWith は、gitの作業ツリーの外にあるpathsを全部送るときに、--rootで渡すフォルダーを返す。
func folderWith(paths []string) (string, error) {
	root := commonFolder(paths)
	if copied := CopyOf(root); copied != "" {
		root = copied
	}
	if CheckRoot(root) != nil {
		return "", scattered(paths[0], paths[len(paths)-1])
	}
	return root, nil
}

// CopyOf は、directoryが、gitの作業ツリーの外か.gitignoreの対象にあるSciaの複製の中なら、複製のいちばん上を返す。複製は、全体を送る。
func CopyOf(directory string) string {
	top := ""
	for dir := directory; dir != filepath.Dir(dir); dir = filepath.Dir(dir) {
		if buildcommand.IsScia(dir) && repositoryOf(dir) == "" {
			top = dir
		}
	}
	return top
}

// どちらのMacにも同じものがある場所
var sharedFolders = []string{"/Applications", "/Library", "/System", "/bin", "/dev", "/opt/homebrew", "/sbin", "/usr"}

// OnlyOnThisMac は、pathが、別のMacへ送るrootの外にある、このMacの場所かを返す。まだないファイルでも、いちばん上のフォルダーがあれば、このMacの場所とみなす。
func OnlyOnThisMac(path, root string) bool {
	if !filepath.IsAbs(path) || path == "/" || !exists("/"+strings.Split(path, "/")[1]) {
		return false
	}
	if target, err := filepath.EvalSymlinks(path); err == nil {
		path = target
	}
	// まだないファイルでは、/tmpと/varが/privateの下に置き換わらない。
	path, root = strings.TrimPrefix(filepath.Clean(path), "/private"), strings.TrimPrefix(root, "/private")
	return !contains(root, path) && !slices.ContainsFunc(sharedFolders, func(folder string) bool { return contains(folder, path) })
}
func scattered(paths ...string) error {
	return fmt.Errorf("別のMacへ送れるのは1つのフォルダーの下だけですが、このコマンドは離れた場所のファイルを使います: %s\n1つのフォルダーの下に集めると頼めます。作業ツリーの中では、.gitignoreの対象でない場所に置きます。Package.swiftに書く場所は、相対パスにします。", Words(paths))
}

// CheckRoot は、送る範囲として広すぎるフォルダーを断る。
func CheckRoot(root string) error {
	temporary, err := filepath.EvalSymlinks(os.TempDir())
	if strings.Count(root, "/") <= 2 || (err == nil && contains(root, temporary)) {
		return fmt.Errorf("error: 送る範囲が広すぎます。要るファイルだけを入れたフォルダーを渡してください: %s", root)
	}
	return nil
}

// startOf は、コマンドが読むパスの、もとになる場所を返す。
func startOf(command []string, directory string) string {
	path := ""
	switch command[0] {
	case "swift":
		path, _ = buildcommand.PackagePath(command[1:])
	case "make":
		path = buildcommand.ParseMake(command[1:]).Directory
	}
	if filepath.IsAbs(path) {
		return path
	}
	return filepath.Join(directory, path)
}

// reads は、baseで走らせるコマンドが読むファイルとフォルダーを返す。
func reads(command []string, base string) []string {
	switch command[0] {
	case "swift":
		return packages(base)
	case "swiftc":
		var paths []string
		for _, arg := range command[1:] {
			if !strings.HasSuffix(arg, ".swift") {
				continue
			}
			if !filepath.IsAbs(arg) {
				paths = append(paths, base)
				arg = filepath.Join(base, arg)
			}
			// 展開する前の文面を読むhookでは、グロブのことがある。
			found, _ := filepath.Glob(arg)
			paths = append(paths, resolved(found)...)
		}
		if len(paths) > 0 {
			return paths
		}
	}
	return []string{base}
}

var localPackage = regexp.MustCompile(`\.package\(\s*(?:name:\s*"[^"]*",\s*)?path:\s*"([^"]+)"`)

// packages は、baseでビルドするパッケージと、それが参照する手元のパッケージのフォルダーを返す。
func packages(base string) []string {
	for dir := base; dir != filepath.Dir(dir); dir = filepath.Dir(dir) {
		if exists(filepath.Join(dir, "Package.swift")) {
			base = dir
			break
		}
	}
	found := []string{base}
	for i := 0; i < len(found); i++ {
		data, err := os.ReadFile(filepath.Join(found[i], "Package.swift"))
		if err != nil {
			continue
		}
		for _, match := range localPackage.FindAllSubmatch(data, -1) {
			path := string(match[1])
			if !filepath.IsAbs(path) {
				path = filepath.Join(found[i], path)
			}
			for _, path := range resolved([]string{path}) {
				if !slices.Contains(found, path) {
					found = append(found, path)
				}
			}
		}
	}
	return found
}

// resolved は、あるパスだけを、シンボリックリンクをたどった形で返す。
func resolved(paths []string) []string {
	var result []string
	for _, path := range paths {
		if path, err := filepath.EvalSymlinks(path); err == nil {
			result = append(result, path)
		}
	}
	return result
}

// repositoryOf は、頼むとpathを送る、gitの作業ツリーのいちばん上を返す。gitの作業ツリーの外と、.gitignoreの対象では空を返す。
func repositoryOf(path string) string {
	dir := folderOf(path)
	top, err := git(dir, "rev-parse", "--show-toplevel").Output()
	if err != nil || git(dir, "check-ignore", "-q", path).Run() == nil {
		return ""
	}
	return strings.TrimSpace(string(top))
}

// commonFolder は、どのパスも含む、いちばん下のフォルダーを返す。
func commonFolder(paths []string) string {
	folder := folderOf(paths[0])
	for _, path := range paths[1:] {
		for !contains(folder, path) {
			folder = filepath.Dir(folder)
		}
	}
	return folder
}
func folderOf(path string) string {
	if info, err := os.Stat(path); err == nil && info.IsDir() {
		return path
	}
	return filepath.Dir(path)
}
func contains(folder, path string) bool {
	relative, err := filepath.Rel(folder, path)
	return err == nil && filepath.IsLocal(relative)
}
func git(directory string, args ...string) *exec.Cmd {
	return exec.Command("git", append([]string{"-C", directory}, args...)...)
}
