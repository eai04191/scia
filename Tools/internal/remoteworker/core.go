package remoteworker

import (
	"fmt"
	"os"
	"regexp"
	"scia.tools/internal/testwatch"
	"scia.tools/internal/tool"
	"strings"
	"time"
)

// SciaCoreのテストだけを走らせるターゲット。macOSで走るので、端末もアプリのビルドも使わない。
const coreTarget = "test-core"

// 固まったテストを止めないと、入口は結果を返さず、枠もふさがったままになる。
const coreStallLimit = 60 * time.Second

const (
	// 待ちが終わらないテストは、1件の理由にスタックまで90行近くを出す。
	coreReasonLines = 20
	coreLineLength  = 400
	coreHeadLines   = 200
	coreTailLines   = 100
	coreNames       = 20
)

var (
	terminalColor = regexp.MustCompile(`\x1b\[[0-9;]*m`)
	// 引数に改行が入ると、1つのイベントが複数の行に分かれる。
	caseStarted = regexp.MustCompile(`(?ms)^◇ Test case passing .*? started\.\n`)
	// 落ちたプロセスのコマンドは長く、ほかのイベントの行の途中に入ることがある。
	crashedProcess = regexp.MustCompile(`error: Process '.*' (exited with unexpected signal code \d+)\.?\n?`)
	buildProgress  = regexp.MustCompile(`^(\[|Building for debugging|Failed frontend command:|/\S*/swift-frontend )`)
	emptyXCTest    = regexp.MustCompile(`^(Test Suite 'All tests' |\t Executed 0 tests)`)
	// 始まったテスト、通ったテスト、既知の問題、添付
	quietEvent = regexp.MustCompile(`^[◇✔━⎙]`)
	failedAt   = regexp.MustCompile(`^✘ .+ failed after [0-9.]+ seconds`)
	testRun    = regexp.MustCompile(`^\S+\s+Test run with (\d+) tests? `)
)

func (w *worker) reportCore(code int) error {
	data, err := os.ReadFile(w.log)
	if err != nil {
		return err
	}
	// 手元のファイルとして開けるよう、作業コピーの場所を外す。
	report, ran := coreReport(strings.ReplaceAll(string(data), w.work+"/", ""))
	fmt.Print(report)
	// swift testは、--filterに一致するテストが1件もなくても0で終わる。名前を間違えた回を、通ったものとして返さない。
	if code == 0 && !ran {
		fmt.Println("error: 一致するテストがなく、1件も走っていません")
		code = 1
	}
	return tool.ExitCode(code)
}

// swift testの出力から、ビルドの進捗と、落ちていないテストのイベントを除く。ranは、テストが1件でも走り、最後まで終わったか。
// 残すものを選ぶ形にすると、コンパイラやテストのプロセスが出す知らない形のエラーを落としてしまう。
func coreReport(log string) (report string, ran bool) {
	log = terminalColor.ReplaceAllString(log, "")
	if m := crashedProcess.FindStringSubmatch(log); m != nil {
		log = crashedProcess.ReplaceAllString(log, "") + "error: Process " + m[1] + "\n"
	}
	log = caseStarted.ReplaceAllString(log, "")
	var lines []string
	add := func(line string) {
		if r := []rune(line); len(r) > coreLineLength {
			line = string(r[:coreLineLength]) + "…"
		}
		lines = append(lines, line)
	}
	building, finished := true, false
	// 続きの行（↳か、2つの空白で始まる行）を残すかと、残した数
	keep, kept := true, 0
	for _, line := range strings.Split(log, "\n") {
		switch m := testRun.FindStringSubmatch(line); {
		case m != nil:
			add(line)
			finished, ran = true, m[1] != "0"
			keep = false
		case strings.TrimSpace(line) == "", building && buildProgress.MatchString(line), emptyXCTest.MatchString(line):
		case strings.HasPrefix(line, "✘"):
			add(line)
			keep, kept = !failedAt.MatchString(line), 0
		case quietEvent.MatchString(line):
			building, keep = false, false
		case strings.HasPrefix(line, "↳") || strings.HasPrefix(line, "  "):
			if keep && kept < coreReasonLines {
				add(line)
			} else if keep && kept == coreReasonLines {
				add("  …")
			}
			kept++
		default:
			add(line)
			building = building && !strings.HasPrefix(line, "Build complete!")
			keep, kept = true, 0
		}
	}
	if skipped := len(lines) - coreHeadLines - coreTailLines; skipped > 0 {
		tail := lines[len(lines)-coreTailLines:]
		lines = append(lines[:coreHeadLines:coreHeadLines], fmt.Sprintf("…（%d行を省略）", skipped))
		lines = append(lines, tail...)
	}
	// テストのプロセスが落ちると、どのテストで落ちたかはどこにも出ない。
	if !finished {
		if names := testwatch.RunningTests(log); len(names) > coreNames {
			lines = append(lines, fmt.Sprintf("終わっていないテストが%d件あります", len(names)))
		} else if len(names) > 0 {
			lines = append(lines, "終わっていないテスト: "+strings.Join(names, ", "))
		}
	}
	return strings.Join(lines, "\n") + "\n", ran
}
