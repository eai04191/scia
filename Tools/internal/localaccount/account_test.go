package localaccount

import (
	"encoding/json"
	"encoding/pem"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"scia.tools/internal/tool"
)

func fixture(t *testing.T) (string, string) {
	t.Helper()
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "Tools"), 0755); err != nil {
		t.Fatal(err)
	}
	log := filepath.Join(root, "sim-args")
	t.Setenv("SCIA_TOOLS_ROOT", root)
	t.Setenv("SIM_ARGS", log)
	write(t, filepath.Join(root, "Tools/run"), "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$SIM_ARGS\"\nexit \"${SIM_EXIT:-0}\"\n")
	return root, log
}
func write(t *testing.T, path, data string) {
	t.Helper()
	if err := os.WriteFile(path, []byte(data), 0755); err != nil {
		t.Fatal(err)
	}
}
func assertNotSent(t *testing.T, log string) {
	t.Helper()
	if _, err := os.Stat(log); !os.IsNotExist(err) {
		t.Fatalf("sim called or unexpected stat error: %v", err)
	}
}
func assertSent(t *testing.T, log, instance, token string) {
	t.Helper()
	data, err := os.ReadFile(log)
	if err != nil {
		t.Fatal(err)
	}
	args := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
	if len(args) != 4 || !reflect.DeepEqual(args[:3], []string{"sim", "open", "Scia 1"}) {
		t.Fatalf("sim args: %q", args)
	}
	u, err := url.Parse(args[3])
	if err != nil {
		t.Fatal(err)
	}
	expected := url.Values{"instance": {instance}, "token": {token}, "client_id": {"id +&="}, "client_secret": {"secret +&="}}
	if u.Scheme != "scia-debug" || u.Host != "add-account" || !reflect.DeepEqual(u.Query(), expected) {
		t.Fatalf("URL did not preserve fields: %s", u)
	}
}
func appResponse(w http.ResponseWriter) {
	_ = json.NewEncoder(w).Encode(map[string]string{"client_id": "id +&=", "client_secret": "secret +&="})
}
func TestPasswordWithCustomCA(t *testing.T) {
	root, log := fixture(t)
	var paths []string
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		paths = append(paths, r.URL.Path)
		if r.Method != "POST" {
			t.Errorf("method: %s", r.Method)
		}
		if err := r.ParseMultipartForm(1 << 20); err != nil {
			t.Error(err)
			return
		}
		defer r.MultipartForm.RemoveAll()
		expected := map[string][]string{"client_name": {"Scia"}, "redirect_uris": {"urn:ietf:wg:oauth:2.0:oob"}, "scopes": {"read write"}}
		if r.URL.Path == "/oauth/token" {
			expected = map[string][]string{"grant_type": {"password"}, "username": {"you +&="}, "password": {"pass +&="}, "client_id": {"id +&="}, "client_secret": {"secret +&="}, "scope": {"read write"}}
		}
		if !reflect.DeepEqual(r.MultipartForm.Value, expected) {
			t.Errorf("fields: %#v", r.MultipartForm.Value)
		}
		if r.URL.Path == "/api/v1/apps" {
			appResponse(w)
		} else {
			fmt.Fprint(w, `{"access_token":"token +&=日本語"}`)
		}
	}))
	defer server.Close()
	ca := filepath.Join(root, "ca.pem")
	write(t, ca, string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: server.Certificate().Raw})))
	if err := Run([]string{"Scia 1", server.URL + "/", "you +&=", "--password", "pass +&=", "--cacert", ca}); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(paths, []string{"/api/v1/apps", "/oauth/token"}) {
		t.Fatal(paths)
	}
	assertSent(t, log, server.URL, "token +&=日本語")
}
func TestContainer(t *testing.T) {
	root, log := fixture(t)
	dockerLog := filepath.Join(root, "docker-args")
	t.Setenv("DOCKER_ARGS", dockerLog)
	t.Setenv("PATH", root+string(os.PathListSeparator)+os.Getenv("PATH"))
	write(t, filepath.Join(root, "docker"), "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$DOCKER_ARGS\"\nprintf 'rails log\\nSCIA_TOKEN=token +&=\\n'\n")
	calls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if r.URL.Path != "/api/v1/apps" {
			t.Errorf("unexpected request: %s", r.URL)
		}
		appResponse(w)
	}))
	defer server.Close()
	username := "you'$(false)"
	if err := Run([]string{"Scia 1", server.URL, username, "--container", "web container"}); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(dockerLog)
	if err != nil {
		t.Fatal(err)
	}
	expected := strings.Join([]string{"exec", "-e", "SCIA_CLIENT_ID=id +&=", "-e", "SCIA_USERNAME=" + username, "web container", "bin/rails", "runner", tokenScript}, "\n") + "\n"
	if string(data) != expected || calls != 1 {
		t.Fatalf("docker args=%q, requests=%d", data, calls)
	}
	assertSent(t, log, server.URL, "token +&=")
}
func TestFailuresDoNotSendAccount(t *testing.T) {
	for _, tc := range []struct {
		name, app, token string
		status           int
	}{
		{"registration rejected", `denied`, "", 403},
		{"malformed app", `{`, "", 200},
		{"missing client", `{"client_id":"id"}`, "", 200},
		{"token rejected", `{"client_id":"id","client_secret":"secret"}`, `denied`, 401},
		{"missing token", `{"client_id":"id","client_secret":"secret"}`, `{}`, 200},
		{"empty token", `{"client_id":"id","client_secret":"secret"}`, `{"access_token":""}`, 200},
	} {
		t.Run(tc.name, func(t *testing.T) {
			_, log := fixture(t)
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.URL.Path == "/api/v1/apps" {
					if tc.token == "" {
						w.WriteHeader(tc.status)
					}
					fmt.Fprint(w, tc.app)
				} else {
					w.WriteHeader(tc.status)
					fmt.Fprint(w, tc.token)
				}
			}))
			defer server.Close()
			if err := Run([]string{"Scia 1", server.URL, "you", "--password", "pass"}); err == nil {
				t.Fatal("expected failure")
			}
			assertNotSent(t, log)
		})
	}
}
func TestDockerAndSimulatorFailure(t *testing.T) {
	for _, scenario := range []string{"docker failure", "no token", "sim failure"} {
		t.Run(scenario, func(t *testing.T) {
			root, log := fixture(t)
			t.Setenv("PATH", root+string(os.PathListSeparator)+os.Getenv("PATH"))
			script := "#!/bin/sh\necho rails-log\n"
			if scenario == "docker failure" {
				script += "exit 42\n"
			}
			if scenario == "sim failure" {
				script += "echo SCIA_TOKEN=token\n"
				t.Setenv("SIM_EXIT", "37")
			}
			write(t, filepath.Join(root, "docker"), script)
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { appResponse(w) }))
			defer server.Close()
			err := Run([]string{"Scia 1", server.URL, "you", "--container", "web"})
			if err == nil {
				t.Fatal("expected failure")
			}
			if scenario == "sim failure" {
				if tool.Code(err) != 37 {
					t.Fatal(err)
				}
			} else {
				assertNotSent(t, log)
			}
		})
	}
}
func TestInvalidArguments(t *testing.T) {
	for _, args := range [][]string{nil, {"device", "url", "user"}, {"device", "url", "user", "--password"}, {"device", "url", "user", "--unknown", "x"}, {"device", "url", "user", "--password", "p", "--container", "c"}} {
		if _, err := parse(args); err == nil {
			t.Fatalf("accepted %q", args)
		}
	}
}

func TestUntrustedTLSAndInvalidCA(t *testing.T) {
	root, log := fixture(t)
	calls := 0
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { calls++; appResponse(w) }))
	defer server.Close()
	args := []string{"Scia 1", server.URL, "you", "--password", "pass"}
	if err := Run(args); err == nil {
		t.Fatal("accepted untrusted server certificate")
	}
	ca := filepath.Join(root, "invalid.pem")
	write(t, ca, "not a certificate")
	if err := Run(append(args, "--cacert", ca)); err == nil {
		t.Fatal("accepted invalid CA file")
	}
	if calls != 0 {
		t.Fatalf("unexpected requests: %d", calls)
	}
	assertNotSent(t, log)
}

func TestLocalhostSubdomain(t *testing.T) {
	_, log := fixture(t)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.Host, "scia-test.localhost:") {
			t.Errorf("Host changed: %s", r.Host)
		}
		if r.URL.Path == "/api/v1/apps" {
			appResponse(w)
		} else {
			fmt.Fprint(w, `{"access_token":"token"}`)
		}
	}))
	defer server.Close()
	instance := strings.Replace(server.URL, "127.0.0.1", "scia-test.localhost", 1)
	if err := Run([]string{"Scia 1", instance, "you", "--password", "pass"}); err != nil {
		t.Fatal(err)
	}
	assertSent(t, log, instance, "token")
}
