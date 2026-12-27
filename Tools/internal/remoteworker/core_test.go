package remoteworker

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

const startedRun = `Building for debugging...
[Computing dependencies]
[12 / 23] SciaCoreTests-product
Build complete! (17.33秒)
◇ Test run started.
↳ Testing Library Version: 2503
◇ Suite ReportTests started.
`

func expectReport(t *testing.T, report string, present, absent []string) {
	t.Helper()
	for _, text := range present {
		if !strings.Contains(report, text) {
			t.Errorf("missing %q", text)
		}
	}
	for _, text := range absent {
		if strings.Contains(report, text) {
			t.Errorf("unexpected %q", text)
		}
	}
	if t.Failed() {
		t.Logf("report:\n%s", report)
	}
}

func TestCoreReportKeepsOnlyFailuresWithTheirReasons(t *testing.T) {
	report, ran := coreReport(startedRun + `◇ Test passes() started.
◇ Test comparesValues() started.
◇ Test splitsText(text:) started.
◇ Test case passing 1 argument text → "1行目
2行目" to splitsText(text:) started.
デバッグの出力
✔ Test passes() passed after 0.001 seconds.
➜ Test needsNetwork() skipped.
━ Test expectsAnIssue() recorded a known issue at ReportTests.swift:30:9: Issue recorded
↳ 既知の問題の説明
  その続き
⎙ Attached 'failure-diagnostics.txt' to comparesValues().
↳ Written to '/Users/runner/scia/tree-1/DerivedData/test-logs/failed-attachments-x/failure-diagnostics.txt'.
✘ Test comparesValues() recorded an issue at ReportTests.swift:13:9: Expectation failed: left == right
↳ left == right → false
↳   left → [1, 2, 3]
✘ Test splitsText(text:) recorded an issue with 1 argument text → "1行目
2行目" at ReportTests.swift:20:9: Expectation failed: text.isEmpty
✘ Test comparesValues() failed after 0.001 seconds with 1 issue.
↳ /// テストの説明
✘ Test run with 4 tests in 1 suite failed after 0.002 seconds with 2 issues.
`)
	if !ran {
		t.Error("finished run was reported as not run")
	}
	expectReport(t, report, []string{
		"comparesValues() recorded an issue at ReportTests.swift:13:9", "left → [1, 2, 3]",
		`splitsText(text:) recorded an issue`, "ReportTests.swift:20:9: Expectation failed: text.isEmpty",
		"デバッグの出力", "needsNetwork() skipped", "Test run with 4 tests",
	}, []string{"passes()", "既知の問題", "その続き", "started.", "Attached", "Written to", "テストの説明", "[12 / 23]", "終わっていない"})
}

func TestCoreReportShowsCompileErrorsWithoutBuildCommands(t *testing.T) {
	report, ran := coreReport("Building for debugging...\n[2 / 7] SciaCoreTests-product\n" +
		"Packages/SciaCore/Tests/SciaCoreTests/ReportTests.swift:5:27: \x1b[1;31merror: \x1b[1;39mcannot find 'x' in scope\x1b[0;0m\n" +
		"\x1b[0;36m5 |\x1b[0;0m x\n  \x1b[0;36m|\x1b[0;0m `- \x1b[1;31merror: \x1b[1;39mcannot find 'x' in scope\n" +
		"Failed frontend command:\n/Applications/Xcode.app/usr/bin/swift-frontend -frontend -c\nerror: Build failed\n")
	if ran {
		t.Error("failed build was reported as a run")
	}
	expectReport(t, report, []string{"ReportTests.swift:5:27: error: cannot find 'x' in scope", "5 | x", "  | `- error:", "error: Build failed"}, []string{"\x1b", "swift-frontend", "Failed frontend command", "[2 / 7]"})
}

// 落ちたプロセスのエラーは、ほかのイベントの行の途中に入ることがある。
func TestCoreReportNamesTestsThatNeverFinished(t *testing.T) {
	crash := "error: Process '/usr/libexec/swiftpm-testing-helper --filter ReportTests' exited with unexpected signal code 5"
	for name, log := range map[string]string{
		"before events": crash + "\n" + startedRun + "◇ Test sameName() started.\n◇ Test crashes() started.\n◇ Test sameName() started.\n",
		"inside an event": startedRun + "◇ Test sameName() started.\n◇ Test crashes() started.\n◇ Test case passing 1 argument value → aaa" + crash +
			".\nbbb to crashes() started.\n◇ Test sameName() started.\n",
	} {
		t.Run(name, func(t *testing.T) {
			report, ran := coreReport(log + "✔ Test sameName() passed after 0.001 seconds.\n✔ Test sameName() with 2 test cases passed after 0.001 seconds.\nReport.swift:695: Fatal error: Index out of range\n")
			if ran {
				t.Error("crashed run was reported as finished")
			}
			expectReport(t, report, []string{"error: Process exited with unexpected signal code 5", "Fatal error: Index out of range", "終わっていないテスト: crashes()\n"}, []string{"sameName", "swiftpm-testing-helper", "bbb"})
		})
	}
}

func TestCoreReportStaysShortAndKeepsBothEnds(t *testing.T) {
	var log strings.Builder
	log.WriteString(startedRun + "✘ Test waits() recorded an issue at ReportTests.swift:3:5: Issue recorded\n")
	for i := range 90 {
		fmt.Fprintf(&log, "  スタック%d\n", i)
	}
	for i := range 5000 {
		fmt.Fprintf(&log, "出力%d %s\n", i, strings.Repeat("長", 1000))
	}
	log.WriteString("✘ Test run with 1 test in 1 suite failed after 0.1 seconds with 1 issue.\n")
	report, _ := coreReport(log.String())
	expectReport(t, report, []string{"✘ Test waits()", "スタック0\n", "出力0 ", "出力4999 ", "Test run with 1 test"}, []string{"スタック89", "出力2500 "})
	if lines := strings.Count(report, "\n"); lines > coreHeadLines+coreTailLines+1 {
		t.Errorf("%d lines", lines)
	}
}

func TestCoreRunWithoutMatchingTestsFails(t *testing.T) {
	for _, tc := range []struct {
		name, log  string
		code, want int
	}{
		{"passed", startedRun + "✔ Test run with 1 test in 1 suite passed after 0.001 seconds.\n", 0, 0},
		{"nothing matched", "Build complete! (0.85秒)\nwarning: No matching test cases were run\n", 0, 1},
		{"zero tests", startedRun + "✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.\n", 0, 1},
		{"failed", startedRun + "✘ Test run with 1 test in 1 suite failed after 0.001 seconds with 1 issue.\n", 2, 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			w := worker{ctx: context.Background(), target: coreTarget, log: filepath.Join(t.TempDir(), "make.log"), work: "/Users/runner/scia/tree-1"}
			if err := os.WriteFile(w.log, []byte(tc.log), 0644); err != nil {
				t.Fatal(err)
			}
			if code := tool.Code(w.reportCore(tc.code)); code != tc.want {
				t.Fatalf("exit %d, want %d", code, tc.want)
			}
		})
	}
}
