package agentshim

import (
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/localrun"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"testing"
)

func TestMain(m *testing.M) {
	if filepath.Base(os.Args[0]) == localrun.Mode {
		tool.Main(Run)
	}
	os.Exit(m.Run())
}

func TestRunHereStopsWhenTheOtherSideEndsIt(t *testing.T) {
	inside, outside := net.Pipe()
	defer inside.Close()
	defer outside.Close()
	done := make(chan error, 1)
	go func() {
		done <- runHere(remotejob.NewConn(inside, inside), exec.Command("sleep", "60"), os.Stdin)
	}()
	if err := remotejob.NewConn(outside, outside).SendJSON(remotejob.KindEvent, remotejob.Event{Name: remotejob.EventDone, Code: remotejob.ExitTimeout}); err != nil {
		t.Fatal(err)
	}
	if err := <-done; tool.Code(err) != remotejob.ExitTimeout {
		t.Fatal(err)
	}
}
