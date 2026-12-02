package buildsteps

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"scia.tools/internal/tool"
	"strings"
)

func Buf(args []string) error {
	if runtime.GOOS != "darwin" || (runtime.GOARCH != "arm64" && runtime.GOARCH != "amd64") {
		return fmt.Errorf("error: bufを用意していない環境です: %s-%s", runtime.GOOS, runtime.GOARCH)
	}
	arch, sum := "arm64", "f71b009ebd8530b12fd85b060c6c245e15d6e5110ccc8da48d8b6fa71e59330b"
	if runtime.GOARCH == "amd64" {
		arch = "x86_64"
		sum = "ff6d0979143c661d59178a032c57be883b2ac03dc9bf7d00ffca222b0354bd46"
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	dir := filepath.Join(home, "Library/Caches/scia-tools/buf-1.75.0")
	asset := "buf-Darwin-" + arch
	bin := filepath.Join(dir, asset)
	info, err := os.Stat(bin)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if err != nil || info.Mode()&0111 == 0 {
		data, err := tool.Fetch("https://github.com/bufbuild/buf/releases/download/v1.75.0/" + asset)
		if err != nil {
			return err
		}
		if fmt.Sprintf("%x", sha256.Sum256(data)) != sum {
			return fmt.Errorf("error: 取得したbufのSHA-256が合いません")
		}
		if err := os.MkdirAll(dir, 0755); err != nil {
			return err
		}
		tmp, err := os.CreateTemp(dir, "download.")
		if err != nil {
			return err
		}
		defer os.Remove(tmp.Name())
		if _, err := tmp.Write(data); err != nil {
			tmp.Close()
			return err
		}
		if err := tmp.Chmod(0755); err != nil {
			tmp.Close()
			return err
		}
		if err := tmp.Close(); err != nil {
			return err
		}
		if err := os.Rename(tmp.Name(), bin); err != nil {
			return err
		}
	}
	return tool.Exec(bin, args...)
}

type protoPlugin struct {
	Local string   `json:"local"`
	Out   string   `json:"out"`
	Opt   []string `json:"opt"`
}

func generateProto(proto, out string) error {
	cmd := exec.Command("swift", "build", "--package-path", tool.Path("Packages/SciaCore"), "-c", "release", "--product", "protoc-gen-swift", "--quiet")
	cmd.Stdout = os.Stderr
	cmd.Stderr = os.Stderr
	if err := tool.Wait(cmd); err != nil {
		return err
	}
	data, err := tool.Output("swift", "build", "--package-path", tool.Path("Packages/SciaCore"), "-c", "release", "--show-bin-path")
	if err != nil {
		return err
	}
	template := struct {
		Version string        `json:"version"`
		Plugins []protoPlugin `json:"plugins"`
	}{"v2", []protoPlugin{{filepath.Join(strings.TrimSpace(string(data)), "protoc-gen-swift"), out, []string{"Visibility=Internal", "UseAccessLevelOnImports=true"}}}}
	encoded, err := json.Marshal(template)
	if err != nil {
		return err
	}
	return tool.Run(tool.Path("Tools/run"), "buf", "generate", proto, "--template", string(encoded))
}
func Proto(args []string) error {
	if len(args) != 3 {
		return fmt.Errorf("使い方: Tools/run proto generate|check <.protoのフォルダー> <生成先>")
	}
	switch args[0] {
	case "generate":
		if err := os.RemoveAll(args[2]); err != nil {
			return err
		}
		return generateProto(args[1], args[2])
	case "check":
		if err := tool.Run(tool.Path("Tools/run"), "buf", "lint", args[1]); err != nil {
			return err
		}
		tmp, err := os.MkdirTemp("", "scia-proto-")
		if err != nil {
			return err
		}
		defer os.RemoveAll(tmp)
		if err := generateProto(args[1], tmp); err != nil {
			return err
		}
		if err := exec.Command("diff", "-r", tmp, args[2]).Run(); err != nil {
			return fmt.Errorf("error: 生成したコードが.protoと合っていません。make protoで生成し直してcommitしてください")
		}
		return nil
	default:
		return fmt.Errorf("使い方: Tools/run proto generate|check <.protoのフォルダー> <生成先>")
	}
}
