package knownservers

import (
	"bytes"
	"compress/gzip"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

type fixtureTransport func(*http.Request) (*http.Response, error)

func (f fixtureTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestUpdateWithNoExtraServers(t *testing.T) {
	t.Chdir(t.TempDir())
	path := "Packages/SciaCore/Sources/SciaCore/Auth/Resources/known-servers.txt"
	for _, dir := range []string{"Tools", filepath.Dir(path)} {
		if err := os.MkdirAll(dir, 0755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile("Tools/known-servers-extra.txt", nil, 0644); err != nil {
		t.Fatal(err)
	}
	servers := []server{{"mastodon.social", "mastodon", 2000}}
	for i := range 1000 {
		servers = append(servers, server{fmt.Sprintf("%04d.example", i), "mastodon", 1})
	}
	var compressed bytes.Buffer
	writer := gzip.NewWriter(&compressed)
	if err := json.NewEncoder(writer).Encode(servers); err != nil {
		t.Fatal(err)
	}
	if err := writer.Close(); err != nil {
		t.Fatal(err)
	}
	previous := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = previous })
	http.DefaultTransport = fixtureTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.String() != "https://api.fedidb.org/datasets/servers.json.gz" {
			return nil, fmt.Errorf("unexpected request: %s", r.URL)
		}
		return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(bytes.NewReader(compressed.Bytes()))}, nil
	})
	if err := Run(nil); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSuffix(string(data), "\n"), "\n")
	if len(lines) != 1001 || lines[0] != "mastodon.social" || lines[1000] != "0999.example" {
		t.Fatalf("unexpected generated server list: %d lines", len(lines))
	}
}

func TestFilteringDeduplicationAndRanking(t *testing.T) {
	got := selectServers([]server{{"Mastodon.Social", "mastodon", 100}, {"mastodon.social", "mastodon", 200}, {"a.example", "akkoma", 40}, {"b.example", "sharkey", 40}, {"excluded.example", "misskey", 500}})
	if len(got) != 3 || got[0].Domain != "mastodon.social" || got[0].Monthly != 100 || got[1].Domain != "a.example" || got[2].Domain != "b.example" {
		t.Fatalf("%+v", got)
	}
}
func TestExtraFailsWithoutSupportedSoftwareOrCount(t *testing.T) {
	for _, node := range []string{`{"software":{"name":"mastodon"}}`, `{"software":{"name":"misskey"},"usage":{"users":{"activeMonth":10}}}`, `{"software":{"name":"mastodon"},"usage":{"users":{"activeMonth":"10"}}}`} {
		fetch := func(url string) ([]byte, error) {
			switch url {
			case "https://a.example/.well-known/nodeinfo":
				return []byte(`{"links":[{"rel":"http://nodeinfo.diaspora.software/ns/schema/2.0","href":"https://a.example/nodeinfo"}]}`), nil
			case "https://a.example/nodeinfo":
				return []byte(node), nil
			default:
				return nil, fmt.Errorf("unexpected URL")
			}
		}
		if _, err := extra("a.example", fetch); err == nil {
			t.Fatalf("accepted %s", node)
		}
	}
}
