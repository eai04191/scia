// Package shelltext は、シェルに渡す文面から、起動されるコマンドを読み取る。変数は、その文面の中で値を決めているものと、HOMEなどだけを当てはめる。ほかの変数や$(…)の結果で決まるものは、書かれたとおりに返す。
package shelltext

import (
	"bytes"
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"unicode"
)

// Command は、起動されるコマンドの1つ。
type Command struct {
	// 名前と引数。引用符は外してある
	Words []string
	// 変数を当てはめる前のWords
	Written []string
	// 前に付いた環境変数の設定
	Environment []string
	// 走らせる場所。文面にあるcdのあとなら、その行き先
	Directory string
	// スクリプトのファイルの中にあるときは、そのファイル
	Script string
	// 文面を渡したシェルのPATHで先に見つかるものとは、別のコマンドが見つかりうる。ログインシェルや環境を消すenvの中か、PATHを変えたあとにある
	OwnPath bool
}

// Name は、コマンドの名前を、フォルダーを除いて返す。
func (c Command) Name() string { return filepath.Base(c.Words[0]) }

// Commands は、textをdirectoryで走らせたときに起動されるコマンドを、書かれた順に返す。sh -cやevalの文面と、$(…)と、シェルに渡すヒアドキュメントの中も読む。
func Commands(text, directory string) []Command {
	r := newReader(directory, false)
	r.read(text)
	return r.commands
}

// CommandsWithScripts は、Commandsに加えて、走らせるシェルスクリプトのファイルの中も読む。
func CommandsWithScripts(text, directory string) []Command {
	r := newReader(directory, true)
	r.read(text)
	return r.commands
}

// スクリプトがスクリプトを走らせるときに、たどる深さ
const maximumDepth = 5

// reader は、文面を読んで、見つけたコマンドを集める。
type reader struct {
	directory string
	scripts   bool
	script    string
	ownPath   bool
	depth     int
	// 文面の中で決まった変数の値
	variables map[string]string
	// 文面の中で書き出したファイルの中身
	written  map[string]string
	commands []Command
}

func newReader(directory string, scripts bool) *reader {
	return &reader{directory: directory, scripts: scripts, variables: map[string]string{}, written: map[string]string{}}
}

func (r *reader) read(text string) {
	if r.depth > maximumDepth {
		return
	}
	r.depth++
	s := &scanner{text: []rune(text), reader: r}
	s.list(0)
	r.depth--
}

// heredoc は、コマンドの標準入力に渡す文面。
type heredoc struct {
	delimiter string
	stripTabs bool
	// 区切りを引用符で囲むと、本文の$(…)を展開しない
	literal bool
	target  *simple
}

// simple は、読んでいる途中の1つのコマンド。
type simple struct {
	words []string
	// 標準入力に渡す文面と、ファイル
	input     []string
	inputFile string
	// 標準出力を書くファイル
	output  string
	appends bool
	// 次のリダイレクトに付いた、ファイル記述子の番号
	descriptor string
}

type scanner struct {
	text   []rune
	at     int
	reader *reader
	// 本文が次の行から始まる、まだ読んでいないヒアドキュメント
	pending []heredoc
	// 読んでいる並びの終わり。`…`では、始まりと終わりが同じ文字になる
	end rune
}

func (s *scanner) peek(offset int) rune {
	if s.at+offset < len(s.text) {
		return s.text[s.at+offset]
	}
	return 0
}
func (s *scanner) starts(prefix string) bool {
	return strings.HasPrefix(string(s.text[s.at:min(len(s.text), s.at+len(prefix))]), prefix)
}

// list は、区切りで分かれたコマンドの並びを、endまで読む。
func (s *scanner) list(end rune) {
	outer, restore := s.end, func() {}
	s.end = end
	if end != 0 {
		restore = s.reader.isolate()
	}
	defer func() { s.end = outer; restore() }()
	current := &simple{}
	var finished []*simple
	report := func() {
		for _, command := range finished {
			s.reader.add(command)
		}
		finished = nil
	}
	finish := func() {
		if len(current.words) > 0 {
			finished = append(finished, current)
		}
		current = &simple{}
		// ヒアドキュメントの本文は、次の行から始まる。
		if len(s.pending) == 0 {
			report()
		}
	}
	defer func() { finish(); report() }()
	for s.at < len(s.text) {
		c := s.peek(0)
		switch {
		case c == end && end != 0:
			s.at++
			return
		case c == '\n':
			s.at++
			finish()
			s.heredocs()
			report()
		case unicode.IsSpace(c):
			s.at++
		case c == '\\' && s.peek(1) == '\n':
			s.at += 2
		case c == '#':
			for s.at < len(s.text) && s.peek(0) != '\n' {
				s.at++
			}
		case c == '&' && s.peek(1) == '>':
			s.at++
			s.redirect(current)
		case strings.ContainsRune(";&|", c):
			s.at++
			finish()
		case s.starts("(("):
			s.skipTo("))")
		case c == '(':
			s.at++
			finish()
			s.list(')')
		case c == ')':
			// caseの分岐の終わり
			s.at++
			finish()
		case c == '<' || c == '>':
			s.redirect(current)
		default:
			start := s.at
			word := s.word()
			if next := s.peek(0); (next == '<' || next == '>') && isNumber(word) && s.at-start == len(word) {
				current.descriptor = word
				continue
			}
			if s.peek(0) == '(' && strings.HasSuffix(word, "=") && len(current.words) == 0 {
				s.array()
				word += arrayValue
			}
			current.words = append(current.words, word)
		}
	}
}

// 配列の値の代わりに置くもの。中身は読まない
const arrayValue = "("

func isNumber(word string) bool {
	return word != "" && strings.Trim(word, "0123456789") == ""
}
func (s *scanner) skipTo(end string) {
	for s.at < len(s.text) && !s.starts(end) {
		s.at++
	}
	s.at = min(len(s.text), s.at+len(end))
}

// array は、配列に入れる値を読み飛ばす。値の中の$(…)は走る。
func (s *scanner) array() {
	s.at++
	for s.at < len(s.text) && s.peek(0) != ')' {
		if before := s.at; s.word() == "" && s.at == before {
			s.at++
		}
	}
	s.at++
}

// redirect は、リダイレクトを読む。行き先のファイルは、コマンドの引数にしない。
func (s *scanner) redirect(command *simple) {
	descriptor := command.descriptor
	command.descriptor = ""
	switch {
	case s.starts("<<<"):
		s.at += 3
		s.spaces()
		command.input = append(command.input, s.word())
	case s.starts("<<"):
		s.at += 2
		h := heredoc{target: command, stripTabs: s.peek(0) == '-'}
		if h.stripTabs {
			s.at++
		}
		s.spaces()
		start := s.at
		h.delimiter = s.word()
		h.literal = strings.ContainsAny(string(s.text[start:s.at]), `'"\`)
		s.pending = append(s.pending, h)
	case s.starts("<(") || s.starts(">("):
		s.at += 2
		s.list(')')
		// 読み書きするファイルのパスに置き換わる。
		command.words = append(command.words, "/dev/fd")
	default:
		start := s.at
		for s.at < len(s.text) && strings.ContainsRune("<>&|", s.peek(0)) {
			s.at++
		}
		operator := string(s.text[start:s.at])
		s.spaces()
		switch target := s.word(); {
		case operator[0] == '<':
			command.inputFile = target
		case descriptor == "" || descriptor == "1":
			command.output, command.appends = target, strings.Contains(operator, ">>")
		}
	}
}
func (s *scanner) spaces() {
	for s.peek(0) == ' ' || s.peek(0) == '\t' {
		s.at++
	}
}

// heredocs は、行の終わりまでに出てきたヒアドキュメントの本文を、順に読む。
func (s *scanner) heredocs() {
	for _, h := range s.pending {
		var body []string
		for s.at < len(s.text) {
			start := s.at
			for s.at < len(s.text) && s.peek(0) != '\n' {
				s.at++
			}
			line := string(s.text[start:s.at])
			s.at++
			if h.stripTabs {
				line = strings.TrimLeft(line, "\t")
			}
			if line == h.delimiter {
				break
			}
			body = append(body, line)
		}
		s.at = min(s.at, len(s.text))
		text := strings.Join(body, "\n")
		if !h.literal {
			expansion := &scanner{text: []rune(text), reader: s.reader}
			expansion.quoted(0)
		}
		h.target.input = append(h.target.input, text)
	}
	s.pending = nil
}

// word は、空白か区切りまでの1語を、引用符を外して読む。
func (s *scanner) word() string {
	var b strings.Builder
	for s.at < len(s.text) {
		c := s.peek(0)
		switch {
		case unicode.IsSpace(c) || strings.ContainsRune(";&|()<>", c) || (c == '`' && s.end == '`'):
			return b.String()
		case c == '\\':
			if s.peek(1) != '\n' && s.at+1 < len(s.text) {
				b.WriteRune(s.peek(1))
			}
			s.at += 2
		case c == '\'':
			s.at++
			start := s.at
			s.skipTo("'")
			b.WriteString(strings.TrimSuffix(string(s.text[start:s.at]), "'"))
		case c == '"':
			s.at++
			b.WriteString(s.quoted('"'))
		case s.starts("$'"):
			s.at += 2
			for s.at < len(s.text) && s.peek(0) != '\'' {
				if s.peek(0) == '\\' {
					s.at++
				}
				b.WriteRune(s.peek(0))
				s.at++
			}
			s.at++
		default:
			b.WriteString(s.expansion())
		}
	}
	s.at = min(s.at, len(s.text))
	return b.String()
}

// quoted は、二重引用符の中を、endまで読む。
func (s *scanner) quoted(end rune) string {
	var b strings.Builder
	for s.at < len(s.text) {
		c := s.peek(0)
		switch {
		case c == end && end != 0:
			s.at++
			return b.String()
		case c == '\\' && strings.ContainsRune("\"\\$`\n", s.peek(1)):
			if s.peek(1) != '\n' {
				b.WriteRune(s.peek(1))
			}
			s.at += 2
		default:
			b.WriteString(s.expansion())
		}
	}
	return b.String()
}

// expansion は、1文字か、その場所から始まる展開を読み、書かれたとおりに返す。中で走るコマンドも集める。
func (s *scanner) expansion() string {
	start := s.at
	switch {
	case s.starts("$(("):
		s.skipTo("))")
	case s.starts("$("):
		s.at += 2
		s.list(')')
	case s.starts("${"):
		s.skipTo("}")
	case s.peek(0) == '`':
		s.at++
		s.list('`')
	default:
		s.at++
	}
	return string(s.text[start:s.at])
}

var (
	control    = []string{"if", "then", "elif", "else", "while", "until", "do", "!", "{"}
	assignment = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*\+?=`)
	shells     = []string{"bash", "sh", "zsh", "dash", "ksh"}
)

// wrapper は、あとに書いたコマンドを走らせるコマンド。
type wrapper struct {
	// 値を次の引数で受け取る、1文字のオプション
	valued string
	// コマンドの前に書く、オプションでない引数の数
	operands int
	// 付けると環境を引き継がなくなる、1文字のオプション。*なら、付けなくても引き継がない
	clears string
	// 付けると、走らせずに場所などを答える、1文字のオプション
	asks string
}

var wrappers = map[string]wrapper{
	"env": {valued: "uSPC", clears: "i"}, "sudo": {valued: "ugpCrtThRDU", clears: "*"}, "doas": {valued: "uC", clears: "*"}, "nohup": {}, "command": {asks: "vV"}, "exec": {valued: "a"}, "builtin": {}, "noglob": {}, "nocorrect": {},
	"xargs": {valued: "ILnPsEJRSd"}, "caffeinate": {valued: "tw"}, "nice": {valued: "n"}, "time": {valued: "fo"}, "gtime": {valued: "fo"}, "timeout": {valued: "sk", operands: 1}, "gtimeout": {valued: "sk", operands: 1},
	"stdbuf": {valued: "ioe"}, "gstdbuf": {valued: "ioe"}, "arch": {valued: "de"}, "setsid": {}, "taskpolicy": {valued: "cdgltsp"},
}

// skip は、ラッパーのオプションを読み飛ばし、走らせるコマンドから先と、環境を引き継がないかを返す。
func (w wrapper) skip(args []string) ([]string, bool) {
	clears := w.clears == "*"
	for len(args) > 0 && strings.HasPrefix(args[0], "-") {
		option := args[0]
		args = args[1:]
		if option == "--" {
			break
		}
		if strings.ContainsAny(option, w.asks) {
			return nil, clears
		}
		if w.clears != "" && (option == "-" || option == "--ignore-environment" || (option[1] != '-' && strings.Contains(option, w.clears))) {
			clears = true
		}
		if value := strings.IndexAny(option, w.valued); !strings.HasPrefix(option, "--") && value == len(option)-1 && len(args) > 0 {
			args = args[1:]
		}
	}
	return args[min(len(args), w.operands):], clears
}

// isolate は、別のプロセスで走る文面を読む前に呼ぶ。中のcdと、変数とPATHの変更は、外には効かないので、返す関数でもとに戻す。
func (r *reader) isolate() func() {
	directory, ownPath, variables := r.directory, r.ownPath, r.variables
	r.variables = maps.Clone(variables)
	return func() { r.directory, r.ownPath, r.variables = directory, ownPath, variables }
}

// 変数の参照。$名前、${名前}、${名前:-値}の形
var reference = regexp.MustCompile(`\$(?:([A-Za-z_][A-Za-z0-9_]*)|\{([A-Za-z_][A-Za-z0-9_]*)(?::?-([^}]*))?\})`)

// 当てはめた値の長さの上限。A=$A$Aのような文を繰り返すと、際限なく長くなる
const maximumValue = 1 << 14

// expand は、値の分かる変数を当てはめる。値の中の参照は、代入のときに当てはめてあるので見ない。
func (r *reader) expand(word string) string {
	if !strings.Contains(word, "$") {
		return word
	}
	return reference.ReplaceAllStringFunc(word, func(written string) string {
		parts := reference.FindStringSubmatch(written)
		name := parts[1] + parts[2]
		if value, found := r.variables[name]; found {
			return value
		}
		switch {
		case name == "PWD" && r.directory != "":
			return r.directory
		case name == "HOME" || name == "TMPDIR":
			return os.Getenv(name)
		case parts[3] != "":
			return parts[3]
		}
		return written
	})
}

// コマンドの場所を調べる$(xcrun --find <名前>)
var toolPath = regexp.MustCompile(`^\$\(\s*xcrun\s+(?:--?sdk\s+\S+\s+)?--?f(?:ind)?\s+([a-z-]+)\s*\)$`)

// value は、変数の値になる文字列に、変数を当てはめる。
func (r *reader) value(word string) string {
	if found := toolPath.FindStringSubmatch(word); found != nil {
		return "/usr/bin/" + found[1]
	}
	return r.expand(word)
}

// program は、コマンドの名前に、変数を当てはめる。値に空白があれば、bashとshはそこで区切る。
func (r *reader) program(word string) []string {
	if value := r.value(word); value != word {
		return strings.Fields(value)
	}
	return []string{word}
}

// assign は、名前=値の形の設定を記録する。
func (r *reader) assign(setting string) {
	name, value, _ := strings.Cut(setting, "=")
	name, appends := strings.CutSuffix(name, "+")
	value = r.value(value)
	if appends {
		value = r.variables[name] + value
	}
	if value == arrayValue || len(value) > maximumValue {
		delete(r.variables, name)
		return
	}
	r.variables[name] = value
}

// changesPath は、変数の設定が、PATHで先に見つかるビルドのコマンドを変えうるかを返す。
func (r *reader) changesPath(variable string) bool {
	value, found := strings.CutPrefix(variable, "PATH=")
	if !found {
		return false
	}
	for _, dir := range strings.Split(r.expand(value), ":") {
		if dir == "$PATH" || dir == "${PATH}" {
			return false
		}
		for _, name := range []string{"make", "swift", "xcrun", "xcodebuild"} {
			if _, err := os.Stat(filepath.Join(r.path(dir), name)); err == nil {
				return true
			}
		}
	}
	return true
}

// add は、読み終えたコマンドを集める。
func (r *reader) add(command *simple) {
	// 前に付けた変数は、そのコマンドだけに効く。変数の設定だけの文とexportは、あとのコマンドにも効く。
	after := r.ownPath
	words, written, environment := r.strip(command.words)
	switch {
	case len(words) > 0:
		after = r.start(Command{Words: words, Written: written, Environment: environment, Directory: r.directory, Script: r.script, OwnPath: r.ownPath}, command, after)
	case len(environment) == len(command.words):
		after = r.ownPath
		for _, setting := range environment {
			r.assign(setting)
		}
	}
	r.ownPath = after
}

// strip は、コマンドの前に付いたものを外し、変数を当てはめる。writtenは、当てはめる前の形。
func (r *reader) strip(words []string) (expanded, written, environment []string) {
	for len(words) > 0 {
		wrapper, wrapped := wrappers[filepath.Base(words[0])]
		switch {
		case slices.Contains(control, words[0]):
			words = words[1:]
		case assignment.MatchString(words[0]):
			environment = append(environment, words[0])
			r.ownPath = r.ownPath || r.changesPath(words[0])
			words = words[1:]
		case wrapped:
			var clears bool
			words, clears = wrapper.skip(words[1:])
			r.ownPath = r.ownPath || clears
		case filepath.Base(words[0]) == "perl" && len(words) > 2 && words[1] == "-e" && strings.Contains(words[2], "exec @ARGV"):
			// macOSにはtimeoutがないので、perl -e 'alarm 60; exec @ARGV'のあとにコマンドを書いて、時間を区切ることがある。
			words = words[min(len(words), 3+strings.Count(words[2], "shift")):]
		case written == nil:
			// 当てはめた名前が、コマンドの前に付くものから始まることがある。
			written, words = words, r.program(words[0])
			for _, word := range written[1:] {
				words = append(words, r.expand(word))
			}
		default:
			return words, written, environment
		}
	}
	return nil, nil, environment
}

// 引数で変数を設定するコマンド
var declarations = []string{"export", "local", "declare", "typeset", "readonly"}

// start は、コマンドを集める。シェルに渡す文面とスクリプトは、その中を読む。このあとのコマンドのOwnPathを返す。afterは、このコマンドを走らせる前の値。
func (r *reader) start(c Command, command *simple, after bool) bool {
	name, args := c.Name(), c.Words[1:]
	r.writes(c, command)
	switch {
	case name == "cd" && len(args) > 0:
		r.directory = r.path(args[len(args)-1])
		return after
	case name == "eval":
		r.read(strings.Join(c.Written[1:], " "))
		return r.ownPath
	case (name == "source" || name == ".") && len(args) > 0:
		r.file(args[0], false)
		return r.ownPath
	case slices.Contains(declarations, name):
		after = after || slices.ContainsFunc(args, r.changesPath)
		for _, setting := range c.Written[1:] {
			if assignment.MatchString(setting) {
				r.assign(setting)
			}
		}
	}
	shell := slices.Contains(shells, name)
	if !shell {
		r.commands = append(r.commands, c)
	}
	restore := r.isolate()
	for _, setting := range c.Environment {
		r.assign(setting)
	}
	if shell {
		r.shell(args, command)
	} else if strings.Contains(c.Words[0], "/") {
		r.file(c.Words[0], true)
	}
	restore()
	return after
}

// writes は、catとteeがヒアドキュメントから書き出すファイルの中身を記録する。書き出してすぐに走らせるスクリプトは、文面を調べるときにはまだない。
func (r *reader) writes(c Command, command *simple) {
	path, appends := r.expand(command.output), command.appends
	if args := c.Words[1:]; c.Name() == "tee" && len(args) > 0 {
		path, appends = args[len(args)-1], slices.Contains(args, "-a")
	} else if c.Name() != "cat" {
		return
	}
	if path == "" || len(command.input) == 0 {
		return
	}
	path = r.path(path)
	text := command.input[len(command.input)-1] + "\n"
	if appends {
		text = r.content(path) + text
	}
	r.written[path] = text
}

// content は、文面の中で書き出したか、もともとあるファイルの中身を返す。
func (r *reader) content(path string) string {
	if text, found := r.written[path]; found || !r.scripts {
		return text
	}
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 1<<20 {
		return ""
	}
	data, err := os.ReadFile(path)
	if err != nil || bytes.IndexByte(data, 0) >= 0 {
		return ""
	}
	return string(data)
}

// shell は、シェルが読む文面を読む。argsは、シェルに渡した引数。
func (r *reader) shell(args []string, command *simple) {
	text, reads := false, false
	for len(args) > 0 && len(args[0]) > 1 && strings.ContainsAny(args[0][:1], "-+") {
		option := args[0]
		args = args[1:]
		if option == "--" {
			break
		}
		if strings.HasPrefix(option, "--") {
			r.ownPath = r.ownPath || option == "--login"
			continue
		}
		name := ""
		if strings.HasSuffix(option, "o") && len(args) > 0 {
			name, args = args[0], args[1:]
		}
		if option[0] == '-' && (strings.Contains(option, "n") || name == "noexec") {
			// 構文を調べるだけで、走らせない。
			return
		}
		r.ownPath = r.ownPath || strings.Contains(option, "l")
		text = text || strings.Contains(option, "c")
		reads = reads || strings.Contains(option, "s")
	}
	switch {
	case text && len(args) > 0:
		r.read(args[0])
	case len(args) > 0 && !reads:
		r.file(args[0], false)
	default:
		for _, input := range command.input {
			r.read(input)
		}
		if command.inputFile != "" {
			r.file(r.expand(command.inputFile), false)
		}
	}
}
func (r *reader) path(path string) string {
	if path == "~" || strings.HasPrefix(path, "~/") {
		home, err := os.UserHomeDir()
		if err != nil {
			return path
		}
		return filepath.Join(home, path[1:])
	}
	if filepath.IsAbs(path) {
		return filepath.Clean(path)
	}
	return filepath.Join(r.directory, path)
}

// 1行目が指すシェルと、そのシェルをログインシェルにするオプション
var shebang = regexp.MustCompile(`^#!.*\b(?:ba|z|da|k)?sh\b(?:.*\s(-\w*l|--login)\b)?`)

// file は、シェルスクリプトのファイルの中を読む。executedは、1行目が指すシェルで走らせるか。
func (r *reader) file(path string, executed bool) {
	if !r.scripts {
		return
	}
	path = r.path(path)
	text := r.content(path)
	first := shebang.FindStringSubmatch(text)
	if first == nil && !slices.Contains([]string{".sh", ".zsh", ".bash", ""}, filepath.Ext(path)) {
		return
	}
	outer := r.script
	r.script = path
	r.ownPath = r.ownPath || (executed && first != nil && first[1] != "")
	r.read(text)
	r.script = outer
}
