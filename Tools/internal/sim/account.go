package sim

import (
	"bytes"
	"encoding/xml"
	"io"
	"path/filepath"
	"strings"
)

// 貸し借りする端末がどれもログインしているサーバー。`AccountRegistry`は、アカウントを`<サーバー>#<アカウントのID>`で並べる。
const sharedAccountServer = "https://stellaria.network"

const (
	currentAccountKey = "accounts.current"
	accountOrderKey   = "accounts.order"
	// `SceneDelegate`が、ウインドウで開いているアカウントを`UISceneSession.userInfo`に入れるキー。
	windowAccountKey = "accountID"
)

// accountSelection は、`plutil -convert xml1`で読んだ設定から、選んでいるアカウントと、アカウントの並びを返す。
func accountSelection(data []byte) (current string, order []string, err error) {
	decoder := xml.NewDecoder(bytes.NewReader(data))
	depth := 0
	key := ""
	for {
		tok, err := decoder.Token()
		if err == io.EOF {
			return current, order, nil
		}
		if err != nil {
			return "", nil, err
		}
		switch t := tok.(type) {
		case xml.StartElement:
			if depth != 2 {
				depth++
				continue
			}
			switch {
			case t.Name.Local == "key":
				if err = decoder.DecodeElement(&key, &t); err != nil {
					return "", nil, err
				}
				continue
			case key == currentAccountKey && t.Name.Local == "string":
				err = decoder.DecodeElement(&current, &t)
			case key == accountOrderKey && t.Name.Local == "array":
				var array struct {
					Strings []string `xml:"string"`
				}
				err = decoder.DecodeElement(&array, &t)
				order = array.Strings
			default:
				err = decoder.Skip()
			}
			if err != nil {
				return "", nil, err
			}
			key = ""
		case xml.EndElement:
			depth--
		}
	}
}

// sharedAccount は、並びのうち、貸し借りする端末がどれもログインしているサーバーのアカウントを返す。なければ空文字列を返す。
func sharedAccount(order []string) string {
	for _, account := range order {
		if strings.HasPrefix(account, sharedAccountServer+"#") {
			return account
		}
	}
	return ""
}

// windowAccountsOtherThan は、ウインドウの保存（`<bundleID>.savedState/<セッション>/userInfo.data`）のうち、`account`ではないアカウントを開いていたものの、アカウントを返す。
func windowAccountsOtherThan(savedState, account string) ([]string, error) {
	files, err := filepath.Glob(filepath.Join(savedState, "*", "userInfo.data"))
	if err != nil {
		return nil, err
	}
	var others []string
	for _, file := range files {
		opened, err := quiet("plutil", "-extract", windowAccountKey, "raw", "-o", "-", file)
		// accountIDのないウインドウは`accounts.current`で開くので、数えない。
		if err != nil {
			continue
		}
		if opened != account {
			others = append(others, opened)
		}
	}
	return others, nil
}
