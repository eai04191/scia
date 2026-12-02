package appinfo

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

func validateLicenseFiles(files map[string]string) error {
	if len(files) == 0 {
		return fmt.Errorf("licenseFilesに確認済みのファイルとSHA-256を登録してください")
	}
	for path, hash := range files {
		if !fs.ValidPath(path) || path == "." || strings.Contains(path, "\\") || path == ".git" || strings.HasPrefix(path, ".git/") {
			return fmt.Errorf("licenseFilesのパスが不正です: %s", path)
		}
		bytes, err := hex.DecodeString(hash)
		if err != nil || len(bytes) != sha256.Size || hash != strings.ToLower(hash) {
			return fmt.Errorf("%sのSHA-256が不正です", path)
		}
	}
	return nil
}

func isLicenseFile(name string) bool {
	stem, _, _ := strings.Cut(strings.ToLower(name), ".")
	switch stem {
	case "license", "licence", "copying", "notice":
		return true
	}
	return false
}

func readLicenseFiles(checkout string, reviewed map[string]string) (map[string]string, error) {
	if !filepath.IsAbs(checkout) {
		return nil, fmt.Errorf("依存のソースの絶対パスがありません")
	}
	root, err := os.OpenRoot(checkout)
	if err != nil {
		return nil, err
	}
	defer root.Close()
	paths := map[string]bool{}
	err = filepath.WalkDir(checkout, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		relative, err := filepath.Rel(checkout, path)
		if err != nil {
			return err
		}
		if relative == ".git" {
			if entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		if !entry.IsDir() && isLicenseFile(entry.Name()) {
			paths[filepath.ToSlash(relative)] = true
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	for path := range reviewed {
		paths[path] = true
	}
	result := map[string]string{}
	for path := range paths {
		stat, err := root.Lstat(path)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return nil, fmt.Errorf("%sを読めません: %w", path, err)
		}
		if !stat.Mode().IsRegular() {
			return nil, fmt.Errorf("%sは通常のファイルではありません", path)
		}
		data, err := root.ReadFile(path)
		if err != nil {
			return nil, fmt.Errorf("%sを読めません: %w", path, err)
		}
		result[path] = fmt.Sprintf("%x", sha256.Sum256(data))
	}
	return result, nil
}
