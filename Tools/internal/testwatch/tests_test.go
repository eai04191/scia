package testwatch

import (
	"slices"
	"testing"
)

func TestRunningTestsIgnoreCasesAndCompletedTests(t *testing.T) {
	log := `◇ Test run started.
◇ Test slow() started.
◇ Test finished() started.
◇ Test case 1 started.
✔ Test finished() passed after 0.1 seconds.
◇ Test broken() started.
✘ Test broken() failed after 0.1 seconds.
◇ Test skipped() started.
━ Test skipped() passed after 0.1 seconds.
`
	if got := runningTests(log); !slices.Equal(got, []string{"slow()"}) {
		t.Fatalf("%v", got)
	}
}
