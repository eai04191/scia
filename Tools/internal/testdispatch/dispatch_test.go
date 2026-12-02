package testdispatch

import (
	"context"
	"os"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
	"testing"
)

func script(t *testing.T, path, body string) {
	t.Helper()
	if err := os.WriteFile(path, []byte("#!/bin/sh\n"+body+"\n"), 0755); err != nil {
		t.Fatal(err)
	}
}
func TestLocalLeaseLifecycle(t *testing.T) {
	for _, tc := range []struct {
		name, held, lent string
		exit             int
		want             string
	}{
		{"borrowed", "", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"already held", "Scia 1", "Scia 1 ready", 0, "acquire --wait 0\n"},
		{"replaced expired lease", "Scia 2", "Scia 1 stale", 0, "acquire --wait 0\nreset Scia 1\nrelease --numbered\n"},
		{"failed test", "", "Scia 1 ready", 37, "acquire --wait 0\nrelease --numbered\n"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			root := t.TempDir()
			t.Chdir(root)
			os.Mkdir("Tools", 0755)
			os.Mkdir("bin", 0755)
			t.Setenv("PATH", filepath.Join(root, "bin")+":"+os.Getenv("PATH"))
			t.Setenv("SCIA_STEP_LOG", filepath.Join(root, "steps"))
			t.Setenv("FIXTURE_HELD", tc.held)
			t.Setenv("FIXTURE_LENT", tc.lent)
			script(t, "Tools/run", `[ "$1" = sim ] || exit 90
shift
case "$1" in
leased) printf '%s\n' "$FIXTURE_HELD"; exit 0;;
acquire) printf '%s\n' "$FIXTURE_LENT";;
esac
printf '%s\n' "$*" >> operations`)
			script(t, "bin/make", "printf '%s\\n' \"$*\" >> make-args\nexit "+stringCode(tc.exit))
			d := dispatcher{ctx: context.Background(), target: "test"}
			if code := tool.Code(d.local()); code != tc.exit {
				t.Fatalf("exit %d", code)
			}
			data, err := os.ReadFile("operations")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != tc.want {
				t.Fatalf("operations: %q", data)
			}
			data, err = os.ReadFile("make-args")
			if err != nil {
				t.Fatal(err)
			}
			if string(data) != "--no-print-directory test-here SIM=Scia 1\n" {
				t.Fatalf("make: %q", data)
			}
		})
	}
}
func stringCode(n int) string {
	if n == 37 {
		return "37"
	}
	return "0"
}
func TestAcceptanceReleasesTicketAndSeparatesSteps(t *testing.T) {
	root := t.TempDir()
	ticket := filepath.Join(root, "ticket")
	os.WriteFile(ticket, nil, 0644)
	log := filepath.Join(root, "steps")
	t.Setenv("SCIA_STEP_LOG", log)
	d := dispatcher{}
	if err := d.acceptance(strings.NewReader("accepted\nscia-step\t100\tcheck\t3\tok\noutput\n"), "runner", ticket); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(ticket); !os.IsNotExist(err) {
		t.Fatal("ticket remains")
	}
	data, err := os.ReadFile(log)
	if err != nil {
		t.Fatal(err)
	}
	if string(data) != "place\tremote runner\n100\tcheck\t3\tok\n" {
		t.Fatalf("steps: %q", data)
	}
}
func TestRefusalKeepsTicket(t *testing.T) {
	ticket := filepath.Join(t.TempDir(), "ticket")
	os.WriteFile(ticket, nil, 0644)
	if err := (dispatcher{}).acceptance(strings.NewReader(""), "runner", ticket); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(ticket); err != nil {
		t.Fatal("refusal removed ticket")
	}
}
func TestLegacyConfigExpansionAndArrays(t *testing.T) {
	root := t.TempDir()
	path := filepath.Join(root, "config")
	t.Setenv("SCIA_CONFIG_TEST_KEY", "a key")
	os.WriteFile(path, []byte("SCIA_REMOTE_HOST=runner\nSCIA_REMOTE_KEY=\"$SCIA_CONFIG_TEST_KEY\"\nSCIA_REMOTE_SIMS=('Scia 1' 'Scia 2')\n"), 0600)
	conf, err := loadConfig(path)
	if err != nil {
		t.Fatal(err)
	}
	if conf.host != "runner" || conf.key != "a key" || strings.Join(conf.sims, ",") != "Scia 1,Scia 2" {
		t.Fatalf("%+v", conf)
	}
}
