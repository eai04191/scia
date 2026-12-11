package stringcatalog

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestFinishRemovesStaleAndAddsMacValueToTap(t *testing.T) {
	synced := `{
  "sourceLanguage" : "ja",
  "strings" : {
    "%@をタップ" : {
      "comment" : "ボタンの読み上げ。"
    },
    "消した文言" : {
      "extractionState" : "stale"
    },
    "続きを読む" : {

    }
  },
  "version" : "1.0"
}`
	want := `{
  "sourceLanguage" : "ja",
  "strings" : {
    "%@をタップ" : {
      "comment" : "ボタンの読み上げ。",
      "localizations" : {
        "ja" : {
          "variations" : {
            "device" : {
              "mac" : {
                "stringUnit" : {
                  "state" : "translated",
                  "value" : "%@をクリック"
                }
              },
              "other" : {
                "stringUnit" : {
                  "state" : "translated",
                  "value" : "%@をタップ"
                }
              }
            }
          }
        }
      }
    },
    "続きを読む" : {

    }
  },
  "version" : "1.0"
}`
	got, err := Finish([]byte(synced))
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != want {
		t.Fatalf("got:\n%s", got)
	}
	again, err := Finish(got)
	if err != nil || string(again) != want {
		t.Fatalf("仕上げたカタログをもう一度仕上げると変わる: %v\n%s", err, again)
	}
}

// 「タップ」を含む文言にMacの値を付けるとき、ほかの言語の訳は残す。
func TestFinishKeepsOtherLanguages(t *testing.T) {
	synced := `{"sourceLanguage":"ja","strings":{"タップして表示":{"localizations":{"en":{"stringUnit":{"state":"translated","value":"Tap to reveal"}}}}},"version":"1.0"}`
	got, err := Finish([]byte(synced))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(got), "Tap to reveal") || !strings.Contains(string(got), "クリックして表示") {
		t.Fatalf("got:\n%s", got)
	}
}

// xcstringstoolはHTMLの記号と/をエスケープせず、キーと値の間に空白を置き、空のオブジェクトの中に空行を置く。文字列の中の": "と{}は書き換えない。
func TestEncodeMatchesXcodeFormat(t *testing.T) {
	got, err := Encode(map[string]any{"strings": map[string]any{`<p>"a": b</p>/&`: map[string]any{"comment": `x": y`}, "{}": map[string]any{}}, "version": "1.0"})
	if err != nil {
		t.Fatal(err)
	}
	want := `{
  "strings" : {
    "<p>\"a\": b</p>/&" : {
      "comment" : "x\": y"
    },
    "{}" : {

    }
  },
  "version" : "1.0"
}`
	if string(got) != want {
		t.Fatalf("got:\n%s", got)
	}
}

func TestIncludedSkipsDeveloperScreens(t *testing.T) {
	app := catalogs[1]
	for path, want := range map[string]bool{
		"App/Sources/Timeline/PostActionBarView.swift": true,
		"App/Sources/Debug/TuningPanel.swift":          false,
		"App/Sources/DiscomfortReport/Report.swift":    false,
		"App/Resources/Localizable.xcstrings":          false,
		"Packages/SciaCore/Sources/SciaCore/Foo.swift": false,
	} {
		if Included(path, app) != want {
			t.Errorf("%s: %v", path, !want)
		}
	}
	core := catalogs[0]
	if Included("Packages/SciaCore/Sources/SciaCore/Tuning/TuningCatalog.swift", core) || !Included("Packages/SciaCore/Sources/SciaCore/Timeline/PostTexts.swift", core) {
		t.Error("SciaCoreのチューニングだけを外す")
	}
}

func TestInfoPlistTakesUsageDescriptions(t *testing.T) {
	got, err := InfoPlist(map[string]any{
		"CFBundleName":                      "Scia",
		"NSPhotoLibraryAddUsageDescription": "添付ファイルのメディアを写真に保存します。",
		"UISupportedInterfaceOrientations":  []any{"UIInterfaceOrientationPortrait"},
	}, nil)
	if err != nil {
		t.Fatal(err)
	}
	want := `{
  "sourceLanguage" : "ja",
  "strings" : {
    "NSPhotoLibraryAddUsageDescription" : {
      "extractionState" : "extracted_with_value",
      "localizations" : {
        "ja" : {
          "stringUnit" : {
            "state" : "new",
            "value" : "添付ファイルのメディアを写真に保存します。"
          }
        }
      }
    }
  },
  "version" : "1.0"
}`
	if string(got) != want {
		t.Fatalf("got:\n%s", got)
	}
	if _, err := InfoPlist(map[string]any{"CFBundleName": "Scia"}, nil); err == nil || !strings.Contains(err.Error(), "UsageDescription") {
		t.Fatalf("許可の文言がないInfo.plistを通した: %v", err)
	}
}

// Info.plistの文言を変えても、ほかの言語の訳は残す。Info.plistから消えた文言は除く。
func TestInfoPlistKeepsOtherLanguages(t *testing.T) {
	current := `{"sourceLanguage":"ja","strings":{"NSCameraUsageDescription":{"extractionState":"extracted_with_value","localizations":{"ja":{"stringUnit":{"state":"new","value":"撮影します。"}}}},"NSPhotoLibraryAddUsageDescription":{"extractionState":"extracted_with_value","localizations":{"en":{"stringUnit":{"state":"translated","value":"Save to Photos."}},"ja":{"stringUnit":{"state":"new","value":"写真に保存します。"}}}}},"version":"1.0"}`
	got, err := InfoPlist(map[string]any{"NSPhotoLibraryAddUsageDescription": "添付ファイルのメディアを写真に保存します。"}, []byte(current))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"Save to Photos.", "添付ファイルのメディアを写真に保存します。"} {
		if !strings.Contains(string(got), want) {
			t.Errorf("%q がない:\n%s", want, got)
		}
	}
	if strings.Contains(string(got), "NSCameraUsageDescription") || strings.Contains(string(got), `"写真に保存します。"`) {
		t.Errorf("Info.plistにない文言か古い値が残った:\n%s", got)
	}
}

// コンパイラーは中身の変わらない.stringsdataを上書きしないので、.oがソースより新しければ、.stringsdataが古くても読む。
func TestStringsdataFilesTakesObjectAsCompiledTime(t *testing.T) {
	root := t.TempDir()
	objects := filepath.Join(root, "objects")
	source := filepath.Join(root, "App/Sources/Feature.swift")
	stringsdata := filepath.Join(objects, "Feature.stringsdata")
	object := filepath.Join(objects, "Feature.o")
	for _, path := range []string{source, stringsdata, object} {
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, nil, 0644); err != nil {
			t.Fatal(err)
		}
	}
	mapping, err := json.Marshal(map[string]any{source: map[string]any{"object": object}})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(objects, "Scia-OutputFileMap.json"), mapping, 0644); err != nil {
		t.Fatal(err)
	}
	catalog := Catalog{Module: "Scia", Sources: "App/Sources/"}
	base := time.Now()
	setTimes := func(stringsdataTime, sourceTime, objectTime time.Duration) {
		for path, offset := range map[string]time.Duration{stringsdata: stringsdataTime, source: sourceTime, object: objectTime} {
			if err := os.Chtimes(path, base.Add(offset), base.Add(offset)); err != nil {
				t.Fatal(err)
			}
		}
	}

	setTimes(0, time.Minute, 2*time.Minute)
	if files, err := stringsdataFiles(root, objects, catalog); err != nil || len(files) != 1 {
		t.Fatalf("ソースのあとにコンパイルしたのに読まない: %v %v", files, err)
	}
	setTimes(0, 2*time.Minute, time.Minute)
	if _, err := stringsdataFiles(root, objects, catalog); err == nil || !strings.Contains(err.Error(), "make build") {
		t.Fatalf("コンパイルしたあとに変えたソースを読んだ: %v", err)
	}
}

// コンパイラーは中身の変わらない.oも上書きしないので、ソースをコンパイルし直しても.oと.stringsdataが古いまま残ることがある。
// コンパイルのたびに書く診断ファイル（.dia）がソースより新しければ読む。
func TestStringsdataFilesTakesDiagnosticsAsCompiledTime(t *testing.T) {
	root := t.TempDir()
	objects := filepath.Join(root, "objects")
	source := filepath.Join(root, "App/Sources/Feature.swift")
	stringsdata := filepath.Join(objects, "Feature.stringsdata")
	object := filepath.Join(objects, "Feature.o")
	diagnostics := filepath.Join(objects, "Feature.dia")
	for _, path := range []string{source, stringsdata, object, diagnostics} {
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, nil, 0644); err != nil {
			t.Fatal(err)
		}
	}
	mapping, err := json.Marshal(map[string]any{source: map[string]any{"object": object, "diagnostics": diagnostics}})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(objects, "Scia-OutputFileMap.json"), mapping, 0644); err != nil {
		t.Fatal(err)
	}
	catalog := Catalog{Module: "Scia", Sources: "App/Sources/"}
	base := time.Now()
	setTimes := func(diagnosticsTime time.Duration) {
		for path, offset := range map[string]time.Duration{stringsdata: 0, object: 0, source: time.Minute, diagnostics: diagnosticsTime} {
			if err := os.Chtimes(path, base.Add(offset), base.Add(offset)); err != nil {
				t.Fatal(err)
			}
		}
	}

	setTimes(2 * time.Minute)
	if files, err := stringsdataFiles(root, objects, catalog); err != nil || len(files) != 1 {
		t.Fatalf("ソースのあとにコンパイルしたのに読まない: %v %v", files, err)
	}
	setTimes(0)
	if _, err := stringsdataFiles(root, objects, catalog); err == nil || !strings.Contains(err.Error(), "make build") {
		t.Fatalf("コンパイルしたあとに変えたソースを読んだ: %v", err)
	}
}
