// Package shelltext は、シェルに渡す文面から、起動されるコマンドを読み取る。文面を展開はしないので、変数や$(…)の結果で決まる名前は、書かれたとおりに返す。
package shelltext

import (
	"bytes"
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
	r := &reader{directory: directory}
	r.read(text)
	return r.commands
}

// CommandsWithScripts は、Commandsに加えて、走らせるシェルスクリプトのファイルの中も読む。
func CommandsWithScripts(text, directory string) []Command {
	r := &reader{directory: directory, scripts: true}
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
	commands  []Command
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
	outer, directory, ownPath := s.end, s.reader.directory, s.reader.ownPath
	s.end = end
	defer func() {
		s.end = outer
		if end != 0 {
			// 別のプロセスで走るので、中のcdとPATHの変更は外には効かない。
			s.reader.directory, s.reader.ownPath = directory, ownPath
		}
	}()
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
				// リダイレクトするファイル記述子の番号
				continue
			}
			current.words = append(current.words, word)
			if s.peek(0) == '(' && strings.HasSuffix(word, "=") && len(current.words) == 1 {
				s.array()
			}
		}
	}
}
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
		input := s.peek(0) == '<'
		for s.at < len(s.text) && strings.ContainsRune("<>&|", s.peek(0)) {
			s.at++
		}
		s.spaces()
		if target := s.word(); input {
			command.inputFile = target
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
}

var wrappers = map[string]wrapper{
	"env": {valued: "uSPC", clears: "i"}, "sudo": {valued: "ugpCrtThRDU", clears: "*"}, "doas": {valued: "uC", clears: "*"}, "nohup": {}, "command": {}, "exec": {valued: "a"}, "builtin": {}, "noglob": {}, "nocorrect": {},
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
		if w.clears != "" && (option == "-" || option == "--ignore-environment" || (option[1] != '-' && strings.Contains(option, w.clears))) {
			clears = true
		}
		if value := strings.IndexAny(option, w.valued); !strings.HasPrefix(option, "--") && value == len(option)-1 && len(args) > 0 {
			args = args[1:]
		}
	}
	return args[min(len(args), w.operands):], clears
}

// changesPath は、変数の設定が、PATHで先に見つかるビルドのコマンドを変えうるかを返す。
func (r *reader) changesPath(variable string) bool {
	value, found := strings.CutPrefix(variable, "PATH=")
	if !found {
		return false
	}
	for _, dir := range strings.Split(value, ":") {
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

// add は、読み終えたコマンドを、前に付いたものを外して集める。シェルに渡す文面とスクリプトは、その中を読む。
func (r *reader) add(command *simple) {
	// 前に付けた変数は、そのコマンドだけに効く。変数の設定だけの文とexportは、あとのコマンドにも効く。
	words, after := command.words, r.ownPath
	defer func() { r.ownPath = after }()
	var environment []string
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
		default:
			goto found
		}
	}
	if len(environment) == len(command.words) {
		after = r.ownPath
	}
	return
found:
	name := filepath.Base(words[0])
	if name == "export" {
		after = after || slices.ContainsFunc(words[1:], r.changesPath)
	}
	switch {
	case name == "cd" && len(words) > 1:
		r.directory = r.path(words[len(words)-1])
	case name == "eval":
		r.read(strings.Join(words[1:], " "))
	case slices.Contains(shells, name):
		r.shell(words[1:], command)
	case (name == "source" || name == ".") && len(words) > 1:
		r.file(words[1])
	default:
		r.commands = append(r.commands, Command{Words: words, Environment: environment, Directory: r.directory, Script: r.script, OwnPath: r.ownPath})
		if strings.Contains(words[0], "/") {
			r.file(words[0])
		}
	}
}

// shell は、シェルが読む文面を読む。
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
		r.ownPath = r.ownPath || strings.Contains(option, "l")
		text = text || strings.Contains(option, "c")
		reads = reads || strings.Contains(option, "s")
		if strings.HasSuffix(option, "o") && len(args) > 0 {
			args = args[1:]
		}
	}
	switch {
	case text && len(args) > 0:
		r.nested(func() { r.read(args[0]) })
	case len(args) > 0 && !reads:
		r.file(args[0])
	default:
		for _, input := range command.input {
			r.nested(func() { r.read(input) })
		}
		if command.inputFile != "" {
			r.file(command.inputFile)
		}
	}
}

// nested は、別のプロセスで走る文面を読む。中のcdとPATHの変更は、外には効かない。
func (r *reader) nested(read func()) {
	directory, ownPath := r.directory, r.ownPath
	read()
	r.directory, r.ownPath = directory, ownPath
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

var shebang = regexp.MustCompile(`^#!.*\b(ba|z|da|k)?sh\b`)

// file は、シェルスクリプトのファイルの中を読む。
func (r *reader) file(path string) {
	if !r.scripts {
		return
	}
	path = r.path(path)
	info, err := os.Stat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 1<<20 {
		return
	}
	data, err := os.ReadFile(path)
	if err != nil || bytes.IndexByte(data, 0) >= 0 {
		return
	}
	if !shebang.Match(data) && !slices.Contains([]string{".sh", ".zsh", ".bash", ""}, filepath.Ext(path)) {
		return
	}
	outer := r.script
	r.script = path
	r.nested(func() { r.read(string(data)) })
	r.script = outer
}
