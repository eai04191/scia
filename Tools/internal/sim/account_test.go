package sim

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestAccountSelectionReadsCurrentAndOrderAtRoot(t *testing.T) {
	data := []byte(`<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>nested</key>
	<dict>
		<key>accounts.current</key>
		<string>https://nested.example#1</string>
	</dict>
	<key>accounts.current</key>
	<string>https://glitch.localhost:8443#117714768491509344</string>
	<key>settings.flag</key>
	<true/>
	<key>accounts.order</key>
	<array>
		<string>https://stellaria.network#117434027107891576</string>
		<string>https://glitch.localhost:8443#117714768491509344</string>
	</array>
</dict>
</plist>`)

	current, order, err := accountSelection(data)
	if err != nil {
		t.Fatal(err)
	}
	if current != "https://glitch.localhost:8443#117714768491509344" {
		t.Errorf("current = %q", current)
	}
	want := []string{"https://stellaria.network#117434027107891576", "https://glitch.localhost:8443#117714768491509344"}
	if !slices.Equal(order, want) {
		t.Errorf("order = %q, want %q", order, want)
	}
}

func TestSharedAccountMatchesServerExactly(t *testing.T) {
	order := []string{"https://stellaria.network.localhost#1", "https://glitch.localhost#2", "https://stellaria.network#3"}
	if got := sharedAccount(order); got != "https://stellaria.network#3" {
		t.Errorf("sharedAccount = %q", got)
	}
	if got := sharedAccount([]string{"https://glitch.localhost#2"}); got != "" {
		t.Errorf("sharedAccount without the shared server = %q", got)
	}
}

func TestWindowAccountsOtherThanListsOnlyWindowsOnOtherAccounts(t *testing.T) {
	savedState := t.TempDir()
	windows := map[string]string{
		"shared":     `<dict><key>accountID</key><string>https://stellaria.network#3</string></dict>`,
		"local":      `<dict><key>accountID</key><string>https://glitch.localhost:8443#2</string></dict>`,
		"no-account": `<dict><key>other</key><string>x</string></dict>`,
	}
	for name, body := range windows {
		dir := filepath.Join(savedState, name)
		if err := os.Mkdir(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		plist := `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0">` + body + `</plist>`
		if err := os.WriteFile(filepath.Join(dir, "userInfo.data"), []byte(plist), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	others, err := windowAccountsOtherThan(savedState, "https://stellaria.network#3")
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(others, []string{"https://glitch.localhost:8443#2"}) {
		t.Errorf("others = %q", others)
	}
}
