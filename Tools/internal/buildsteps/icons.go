package buildsteps

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/previewavatar"
	"scia.tools/internal/tool"
)

func RenderIconPreviews(args []string) error {
	for _, name := range []string{"DEVELOPER_DIR", "TARGET_BUILD_DIR", "UNLOCALIZED_RESOURCES_FOLDER_PATH", "SRCROOT", "SCIA_APP_ICON"} {
		if os.Getenv(name) == "" {
			return fmt.Errorf("%sがありません", name)
		}
	}
	root, out := os.Getenv("SRCROOT"), filepath.Join(os.Getenv("TARGET_BUILD_DIR"), os.Getenv("UNLOCALIZED_RESOURCES_FOLDER_PATH"))
	ictool := filepath.Join(filepath.Dir(os.Getenv("DEVELOPER_DIR")), "Applications/Icon Composer.app/Contents/Executables/ictool")
	trail := filepath.Join(root, "App/Resources/AppIcon.icon/Assets/trail.svg")
	data, err := os.ReadFile(trail)
	if err != nil {
		return err
	}
	// ictoolはAssetsのシンボリックリンクを正しく描けないため、複製した軌跡の一致を確認する。
	for _, name := range []string{"AppIconLight", "AppIconTry"} {
		path := filepath.Join(root, "App/Resources", name+".icon/Assets/trail.svg")
		other, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if !bytes.Equal(data, other) {
			return fmt.Errorf("error: %s が %s と違います。軌跡の形を変えたら、ほかのアイコンにも同じファイルをコピーしてください", path, trail)
		}
	}
	for _, pair := range [][2]string{{os.Getenv("SCIA_APP_ICON"), "AppIcon"}, {"AppIconLight", "AppIconLight"}} {
		cmd := exec.Command(ictool, filepath.Join(root, "App/Resources", pair[0]+".icon"), "--export-image", "--output-file", filepath.Join(out, pair[1]+"Preview@3x.png"), "--platform", "iOS", "--rendition", "Default", "--width", "180", "--height", "180", "--scale", "1")
		cmd.Stderr = os.Stderr
		if err := tool.Wait(cmd); err != nil {
			return err
		}
	}
	work, err := os.MkdirTemp("", "scia-icon-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(work)
	return previewavatar.Run([]string{ictool, filepath.Join(root, "App/Resources", os.Getenv("SCIA_APP_ICON")+".icon"), work, filepath.Join(out, "AppIconSquarePreview.png"), filepath.Join(out, "AppIconSquarePreviewAnimated.mp4")})
}
