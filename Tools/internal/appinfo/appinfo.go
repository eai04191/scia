package appinfo

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/url"
	"os"
	"regexp"
	"scia.tools/internal/tool"
	"sort"
	"strings"
)

type Link struct{ Key, URL string }
type Links []Link

func (l *Links) UnmarshalJSON(data []byte) error {
	d := json.NewDecoder(bytes.NewReader(data))
	if _, err := d.Token(); err != nil {
		return err
	}
	for d.More() {
		k, err := d.Token()
		if err != nil {
			return err
		}
		key, ok := k.(string)
		if !ok {
			return fmt.Errorf("invalid link key")
		}
		var value string
		if err = d.Decode(&value); err != nil {
			return err
		}
		*l = append(*l, Link{key, value})
	}
	_, err := d.Token()
	return err
}

type Item struct {
	Name   string  `json:"name"`
	Site   *string `json:"site"`
	GitHub *string `json:"github"`
	Handle *string `json:"handle"`
}
type Section struct {
	Header string `json:"header"`
	Readme bool   `json:"readme"`
	Items  []Item `json:"items"`
}
type License struct {
	ID        string  `json:"id,omitempty"`
	Name      string  `json:"name"`
	License   string  `json:"license"`
	Copyright string  `json:"copyright"`
	Usage     string  `json:"usage"`
	Source    *string `json:"source"`
	URL       *string `json:"licenseURL"`
	App       bool    `json:"app"`
}
type Info struct {
	Dependencies []Dependency `json:"dependencies"`
	Name         string       `json:"name"`
	Links        Links        `json:"links"`
	Contact      struct {
		Email    string `json:"email"`
		Mastodon string `json:"mastodon"`
	} `json:"contact"`
	Acknowledgments []Section `json:"acknowledgments"`
	Licenses        []License `json:"licenses"`
}

func checkKeys(data json.RawMessage, allowed, required []string, where string) error {
	var values map[string]json.RawMessage
	if err := json.Unmarshal(data, &values); err != nil {
		return err
	}
	var unknown, missing []string
	for k := range values {
		found := false
		for _, a := range allowed {
			if k == a {
				found = true
			}
		}
		if !found {
			unknown = append(unknown, k)
		}
	}
	for _, k := range required {
		if _, ok := values[k]; !ok {
			missing = append(missing, k)
		}
	}
	sort.Strings(unknown)
	sort.Strings(missing)
	list := func(v []string) string { return "['" + strings.Join(v, "', '") + "']" }
	if len(unknown) > 0 {
		return fmt.Errorf("%sに知らないキーがあります: %s", where, list(unknown))
	}
	if len(missing) > 0 {
		return fmt.Errorf("%sに必要なキーがありません: %s", where, list(missing))
	}
	return nil
}
func Read(data []byte) (Info, error) {
	var info Info
	if err := json.Unmarshal(data, &info); err != nil {
		return info, err
	}
	if strings.TrimSpace(info.Name) == "" {
		return info, fmt.Errorf("nameがありません")
	}
	var raw struct {
		Contact         json.RawMessage
		Acknowledgments []json.RawMessage
		Licenses        []json.RawMessage
		Dependencies    []json.RawMessage
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return info, err
	}
	if err := checkKeys(raw.Contact, []string{"email", "mastodon"}, []string{"email", "mastodon"}, "contact"); err != nil {
		return info, err
	}
	handle := regexp.MustCompile(`^[^@\s]+@[^@\s]+$`)
	if !handle.MatchString(info.Contact.Mastodon) {
		return info, fmt.Errorf("contact.mastodonがuser@domainの形ではありません: %s", info.Contact.Mastodon)
	}
	checkURL := func(v, where string) error {
		u, err := url.Parse(v)
		if err != nil || u.Scheme != "https" || u.Host == "" {
			return fmt.Errorf("%sのURLがhttpsのURLではありません: '%s'", where, v)
		}
		return nil
	}
	keyRE := regexp.MustCompile(`^[a-z][A-Za-z0-9]*$`)
	for _, l := range info.Links {
		if !keyRE.MatchString(l.Key) {
			return info, fmt.Errorf("linksのキーがSwiftの名前にできません: %s", l.Key)
		}
		if err := checkURL(l.URL, "links."+l.Key); err != nil {
			return info, err
		}
	}
	for i, section := range info.Acknowledgments {
		if err := checkKeys(raw.Acknowledgments[i], []string{"header", "readme", "items"}, []string{"header", "readme", "items"}, "acknowledgments"); err != nil {
			return info, err
		}
		var r struct{ Items []json.RawMessage }
		if err := json.Unmarshal(raw.Acknowledgments[i], &r); err != nil {
			return info, err
		}
		for j, item := range section.Items {
			if err := checkKeys(r.Items[j], []string{"name", "site", "github", "handle"}, []string{"name"}, "acknowledgmentsの"+item.Name); err != nil {
				return info, err
			}
			for _, v := range []struct {
				k string
				v *string
			}{{"site", item.Site}, {"github", item.GitHub}} {
				if v.v != nil {
					if err := checkURL(*v.v, item.Name+"の"+v.k); err != nil {
						return info, err
					}
				}
			}
			if item.Handle != nil && (!strings.HasPrefix(*item.Handle, "@") || !handle.MatchString(strings.TrimPrefix(*item.Handle, "@"))) {
				return info, fmt.Errorf("%sのhandleが@user@domainの形ではありません: %s", item.Name, *item.Handle)
			}
		}
	}
	for i, item := range info.Licenses {
		if err := checkKeys(raw.Licenses[i], []string{"id", "name", "license", "copyright", "usage", "source", "licenseURL", "app"}, []string{"name", "license", "copyright", "usage", "app"}, "licensesの"+item.Name); err != nil {
			return info, err
		}
		for _, v := range []struct {
			k string
			v *string
		}{{"source", item.Source}, {"licenseURL", item.URL}} {
			if v.v != nil {
				if err := checkURL(*v.v, item.Name+"の"+v.k); err != nil {
					return info, err
				}
			}
		}
	}
	for i, d := range info.Dependencies {
		if err := checkKeys(raw.Dependencies[i], []string{"identity", "source", "licenseFiles", "publication"}, []string{"identity", "source", "licenseFiles", "publication"}, "dependenciesの"+d.Identity); err != nil {
			return info, err
		}
		var item struct{ Publication json.RawMessage }
		if err := json.Unmarshal(raw.Dependencies[i], &item); err != nil {
			return info, err
		}
		if err := checkKeys(item.Publication, []string{"kind", "licenseId", "reason", "evidenceURL"}, []string{"kind"}, d.Identity+"のpublication"); err != nil {
			return info, err
		}
	}
	if err := validateDependencies(info); err != nil {
		return info, err
	}
	sort.SliceStable(info.Licenses, func(i, j int) bool {
		return strings.ToLower(info.Licenses[i].Name) < strings.ToLower(info.Licenses[j].Name)
	})
	return info, nil
}
func quote(s string) string {
	var b bytes.Buffer
	e := json.NewEncoder(&b)
	e.SetEscapeHTML(false)
	_ = e.Encode(s)
	return strings.TrimSuffix(b.String(), "\n")
}
func swiftURL(s string) string { return "URL(string: " + quote(s) + ")" }
func optionalURL(s *string) string {
	if s == nil {
		return "nil"
	}
	return swiftURL(*s)
}

const generated = "// Config/app-info.jsonからmake app-infoで書き出す。直接編集しない。"

func Swift(info Info) string {
	lines := []string{generated, "import Foundation", "", "enum AppInfo {"}
	for _, l := range info.Links {
		lines = append(lines, "    static let "+l.Key+" = "+swiftURL(l.URL))
	}
	lines = append(lines, "    static let contactEmail = "+quote(info.Contact.Email), "    static let contactMastodon = "+quote(info.Contact.Mastodon), "", "    static let acknowledgmentSections: [AcknowledgmentSection] = [")
	for _, s := range info.Acknowledgments {
		lines = append(lines, "        AcknowledgmentSection(header: "+localized(s.Header)+", items: [")
		for _, item := range s.Items {
			args := []string{"name: " + quote(item.Name)}
			if item.Site != nil {
				args = append(args, "site: "+swiftURL(*item.Site))
			}
			if item.GitHub != nil {
				args = append(args, "github: "+swiftURL(*item.GitHub))
			}
			if item.Handle != nil {
				args = append(args, "account: "+quote(strings.TrimPrefix(*item.Handle, "@")))
			}
			lines = append(lines, "            AcknowledgmentItem("+strings.Join(args, ", ")+"),")
		}
		lines = append(lines, "        ]),")
	}
	lines = append(lines, "    ]", "", "    static let licenses: [LicenseItem] = [")
	for _, l := range info.Licenses {
		if !l.App {
			continue
		}
		lines = append(lines, "        LicenseItem(", "            name: "+quote(l.Name)+",", "            license: "+quote(l.License)+",", "            copyright: "+quote(l.Copyright)+",", "            usage: "+localized(l.Usage)+",", "            source: "+optionalURL(l.Source)+",", "            licenseURL: "+optionalURL(l.URL), "        ),")
	}
	return strings.Join(append(lines, "    ]", "}", ""), "\n")
}

// 使う人に見える文言は、アプリのカタログ（App/Resources/Localizable.xcstrings）から引く。
func localized(text string) string { return "String(localized: " + quote(text) + ")" }
func Core(info Info) string {
	return generated + "\n\n/// 使う人に見える文言に入れるアプリの名前。ホーム画面の名前（`project.yml`の`SCIA_DISPLAY_NAME`）は宣伝の動画を撮るビルドで変えるため、そちらは読まない。\npublic enum AppName {\n    public static let display = " + quote(info.Name) + "\n}\n"
}
func replace(text, name, content string) (string, error) {
	start := "<!-- generated:" + name + " -->"
	end := "<!-- /generated:" + name + " -->"
	i, j := strings.Index(text, start), strings.Index(text, end)
	if strings.Count(text, start) != 1 || strings.Count(text, end) != 1 || j < i {
		return "", fmt.Errorf("error: README.mdに%sと%sがこの順で1つずつありません", start, end)
	}
	return text[:i] + start + "\n\n" + content + "\n\n" + text[j:], nil
}
func Readme(info Info, text string) (string, error) {
	flight := ""
	for _, l := range info.Links {
		if l.Key == "testFlight" {
			flight = l.URL
		}
	}
	var acks, licenses []string
	for _, s := range info.Acknowledgments {
		if !s.Readme {
			continue
		}
		var items []string
		for _, item := range s.Items {
			u := ""
			if item.Site != nil {
				u = *item.Site
			} else if item.GitHub != nil {
				u = *item.GitHub
			} else if item.Handle != nil {
				p := strings.Split(strings.TrimPrefix(*item.Handle, "@"), "@")
				u = "https://" + p[1] + "/@" + p[0]
			}
			v := "- " + item.Name
			if u != "" {
				v = "- [" + item.Name + "](" + u + ")"
			}
			items = append(items, v)
		}
		acks = append(acks, s.Header+"\n\n"+strings.Join(items, "\n"))
	}
	for _, l := range info.Licenses {
		var links []string
		if l.Source != nil {
			links = append(links, "- [配布元]("+*l.Source+")")
		}
		if l.URL != nil {
			links = append(links, "- [ライセンス（"+l.License+"）]("+*l.URL+")")
		}
		paragraphs := []string{l.Copyright, l.Usage}
		if len(links) > 0 {
			paragraphs = append(paragraphs, strings.Join(links, "\n"))
		}
		summary := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(l.Name + "（" + l.License + "）")
		licenses = append(licenses, "<details>\n<summary>"+summary+"</summary>\n\n"+strings.Join(paragraphs, "\n\n")+"\n\n</details>")
	}
	for _, block := range [][2]string{{"testflight", "TestFlight: " + flight}, {"acknowledgments", strings.Join(acks, "\n\n")}, {"licenses", strings.Join(licenses, "\n\n")}} {
		var err error
		text, err = replace(text, block[0], block[1])
		if err != nil {
			return "", err
		}
	}
	return text, nil
}
func Run(args []string) error {
	check := len(args) == 1 && args[0] == "--check"
	if len(args) > 0 && !check {
		return fmt.Errorf("使い方: Tools/run generate-app-info [--check]")
	}
	data, err := os.ReadFile(tool.Path("Config/app-info.json"))
	if err != nil {
		return err
	}
	info, err := Read(data)
	if err != nil {
		return fmt.Errorf("error: Config/app-info.json: %w", err)
	}
	pins, err := readDependencyPins(tool.Root())
	if err != nil {
		return err
	}
	if err := compareDependencies(info, pins); err != nil {
		return err
	}
	data, err = os.ReadFile(tool.Path("README.md"))
	if err != nil {
		return err
	}
	readme, err := Readme(info, string(data))
	if err != nil {
		return err
	}
	outputs := [][2]string{{"App/Sources/Settings/AppInfo.generated.swift", Swift(info)}, {"Packages/SciaCore/Sources/SciaCore/AppName.generated.swift", Core(info)}, {"README.md", readme}}
	var stale []string
	for _, o := range outputs {
		old, err := os.ReadFile(tool.Path(o[0]))
		if err != nil && !os.IsNotExist(err) {
			return err
		}
		if string(old) != o[1] {
			stale = append(stale, o[0])
			if !check {
				if err := os.WriteFile(tool.Path(o[0]), []byte(o[1]), 0644); err != nil {
					return err
				}
			}
		}
	}
	if check && len(stale) > 0 {
		return fmt.Errorf("error: %sがConfig/app-info.jsonと違います。make app-infoで書き出してください", strings.Join(stale, "、"))
	}
	return nil
}
