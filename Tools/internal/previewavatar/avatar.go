package previewavatar

import (
	"encoding/json"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
)

const scale = 0.75
const exportSide = 1024
const side = 512
const moveFrames = 40

// ictoolの角丸と縁が切り抜き範囲に入らないよう、0.75倍に縮小して中央だけを切り抜く。
func Shrink(icon map[string]any, path string) error {
	fill, ok := icon["fill"].(map[string]any)
	if !ok {
		return fmt.Errorf("error: %sの地（fill）の形に対応していません", path)
	}
	if _, ok := fill["linear-gradient"]; ok {
		orientation, ok := fill["orientation"].(map[string]any)
		if !ok {
			return fmt.Errorf("missing fill orientation")
		}
		for _, end := range []string{"start", "stop"} {
			point, ok := orientation[end].(map[string]any)
			if !ok {
				return fmt.Errorf("missing gradient %s", end)
			}
			for _, axis := range []string{"x", "y"} {
				value, ok := point[axis].(float64)
				if !ok {
					return fmt.Errorf("invalid gradient %s", axis)
				}
				point[axis] = 0.5 + (value-0.5)*scale
			}
		}
	} else if _, ok := fill["solid"]; !ok {
		return fmt.Errorf("error: %sの地（fill）の形に対応していません", path)
	}
	groups, ok := icon["groups"].([]any)
	if !ok {
		return fmt.Errorf("missing groups")
	}
	for _, value := range groups {
		group, ok := value.(map[string]any)
		if !ok {
			return fmt.Errorf("invalid group")
		}
		if _, ok := group["position"]; ok {
			return fmt.Errorf("error: %sのグループの位置（position）には対応していません: %v", path, group["name"])
		}
		layers, ok := group["layers"].([]any)
		if !ok {
			return fmt.Errorf("missing layers")
		}
		for _, value := range layers {
			layer, ok := value.(map[string]any)
			if !ok {
				return fmt.Errorf("invalid layer")
			}
			position, ok := layer["position"].(map[string]any)
			if !ok {
				if _, exists := layer["position"]; exists {
					return fmt.Errorf("invalid layer position")
				}
				position = map[string]any{"scale": float64(1), "translation-in-points": []any{float64(0), float64(0)}}
			}
			factor, ok := position["scale"].(float64)
			if !ok {
				return fmt.Errorf("invalid layer scale")
			}
			position["scale"] = factor * scale
			translation, ok := position["translation-in-points"].([]any)
			if !ok {
				return fmt.Errorf("invalid translation")
			}
			for i, v := range translation {
				n, ok := v.(float64)
				if !ok {
					return fmt.Errorf("invalid translation value")
				}
				translation[i] = n * scale
			}
			layer["position"] = position
		}
	}
	return nil
}

type Point struct{ X, Y float64 }
type edge struct {
	points    []Point
	fractions []float64
}
type Trail struct {
	svg               string
	forward, backward edge
}

var pointsRE = regexp.MustCompile(`[ML] (-?[\d.]+) (-?[\d.]+)`)
var pathRE = regexp.MustCompile(` d="[^"]*"`)

func newEdge(points []Point) (edge, error) {
	e := edge{points: points, fractions: make([]float64, len(points))}
	if len(points) == 0 {
		return e, fmt.Errorf("empty trail edge")
	}
	for i := 1; i < len(points); i++ {
		e.fractions[i] = e.fractions[i-1] + math.Hypot(points[i].X-points[i-1].X, points[i].Y-points[i-1].Y)
	}
	total := e.fractions[len(points)-1]
	if total == 0 {
		return e, fmt.Errorf("zero-length trail edge")
	}
	for i := range e.fractions {
		e.fractions[i] /= total
	}
	return e, nil
}
func NewTrail(svg, path string) (Trail, error) {
	t := Trail{svg: svg}
	var points []Point
	for _, m := range pointsRE.FindAllStringSubmatch(svg, -1) {
		x, err := strconv.ParseFloat(m[1], 64)
		if err != nil {
			return t, err
		}
		y, err := strconv.ParseFloat(m[2], 64)
		if err != nil {
			return t, err
		}
		points = append(points, Point{x, y})
	}
	if len(points) < 4 || strings.Count(svg, ` d="`) != 1 {
		return t, fmt.Errorf("error: %sの形に対応していません。点を直線でつないだ1つのpathにしてください", path)
	}
	turn := 0
	for i, p := range points {
		if p.X > points[turn].X {
			turn = i
		}
	}
	var err error
	t.forward, err = newEdge(points[:turn+1])
	if err != nil {
		return t, err
	}
	back := append([]Point{}, points[turn+1:]...)
	slices.Reverse(back)
	t.backward, err = newEdge(back)
	return t, err
}
func (e edge) point(fraction float64) Point {
	for i := 1; i < len(e.fractions); i++ {
		if e.fractions[i] >= fraction {
			span := e.fractions[i] - e.fractions[i-1]
			ratio := float64(0)
			if span != 0 {
				ratio = (fraction - e.fractions[i-1]) / span
			}
			a, b := e.points[i-1], e.points[i]
			return Point{a.X + (b.X-a.X)*ratio, a.Y + (b.Y-a.Y)*ratio}
		}
	}
	return e.points[len(e.points)-1]
}
func (t Trail) center(f float64) Point {
	a, b := t.forward.point(f), t.backward.point(f)
	return Point{(a.X + b.X) / 2, (a.Y + b.Y) / 2}
}
func (t Trail) Bent(progress float64) (string, error) {
	move := func(e edge) ([]Point, error) {
		var moved []Point
		for i, p := range e.points {
			fraction := e.fractions[i]
			a, b := t.center(max(fraction-0.002, 0)), t.center(min(fraction+0.002, 1))
			dx, dy := b.X-a.X, b.Y-a.Y
			length := math.Hypot(dx, dy)
			if length == 0 {
				return nil, fmt.Errorf("zero-length trail normal")
			}
			envelope := math.Pow(math.Sin(math.Pi*progress), 2)
			reach := 0.75 + 0.25*(1-fraction)
			offset := 45 * envelope * reach * math.Sin(2*math.Pi*(fraction+1.5*progress))
			moved = append(moved, Point{p.X - dy/length*offset, p.Y + dx/length*offset})
		}
		return moved, nil
	}
	forward, err := move(t.forward)
	if err != nil {
		return "", err
	}
	backward, err := move(t.backward)
	if err != nil {
		return "", err
	}
	slices.Reverse(backward)
	var points []string
	for _, p := range append(forward, backward...) {
		points = append(points, fmt.Sprintf("%.1f %.1f", p.X, p.Y))
	}
	return pathRE.ReplaceAllStringFunc(t.svg, func(string) string { return ` d="M ` + strings.Join(points, " L ") + ` Z"` }), nil
}
func Run(args []string) error {
	if len(args) != 5 {
		return fmt.Errorf("使い方: Tools/run render-preview-avatar <ictool> <元の.icon> <作業フォルダー> <静止画の出力> <動画の出力>")
	}
	ictool, source, work, still, video := args[0], args[1], args[2], args[3], args[4]
	base, err := os.ReadFile(filepath.Join(source, "icon.json"))
	if err != nil {
		return err
	}
	var icon struct {
		Groups []struct {
			Layers []struct {
				Image string `json:"image-name"`
			}
		}
	}
	if err = json.Unmarshal(base, &icon); err != nil {
		return err
	}
	count := 0
	for _, g := range icon.Groups {
		for _, l := range g.Layers {
			if l.Image == "trail.svg" {
				count++
			}
		}
	}
	if count != 1 {
		return fmt.Errorf("error: %sに、うねらせる軌跡（trail.svg）のレイヤーが1つだけあるようにしてください", source)
	}
	data, err := os.ReadFile(filepath.Join(source, "Assets/trail.svg"))
	if err != nil {
		return err
	}
	trail, err := NewTrail(string(data), source)
	if err != nil {
		return err
	}
	var frames []string
	quiet := func(name string, args ...string) error {
		cmd := exec.Command(name, args...)
		cmd.Stderr = os.Stderr
		return cmd.Run()
	}
	for i := 0; i <= moveFrames; i++ {
		iconPath := filepath.Join(work, fmt.Sprintf("frame%d.icon", i))
		if _, err = os.Stat(iconPath); err == nil {
			return fmt.Errorf("destination exists: %s", iconPath)
		}
		if err = os.CopyFS(iconPath, os.DirFS(source)); err != nil {
			return err
		}
		bent, err := trail.Bent(float64(i) / float64(moveFrames+1))
		if err != nil {
			return err
		}
		if err = os.WriteFile(filepath.Join(iconPath, "Assets/trail.svg"), []byte(bent), 0644); err != nil {
			return err
		}
		var copied map[string]any
		if err = json.Unmarshal(base, &copied); err != nil {
			return err
		}
		if err = Shrink(copied, filepath.Join(source, "icon.json")); err != nil {
			return err
		}
		data, err = json.Marshal(copied)
		if err != nil {
			return err
		}
		if err = os.WriteFile(filepath.Join(iconPath, "icon.json"), data, 0644); err != nil {
			return err
		}
		exported := filepath.Join(work, fmt.Sprintf("exported%d.png", i))
		cropped := filepath.Join(work, fmt.Sprintf("cropped%d.png", i))
		frame := filepath.Join(work, fmt.Sprintf("frame%d.png", i))
		if err = quiet(ictool, iconPath, "--export-image", "--output-file", exported, "--platform", "iOS", "--rendition", "Default", "--width", "1024", "--height", "1024", "--scale", "1"); err != nil {
			return err
		}
		if err = quiet("sips", "--cropToHeightWidth", "768", "768", exported, "--out", cropped); err != nil {
			return err
		}
		if err = quiet("sips", "--resampleHeightWidth", "512", "512", cropped, "--out", frame); err != nil {
			return err
		}
		frames = append(frames, frame)
	}
	data, err = os.ReadFile(frames[0])
	if err != nil {
		return err
	}
	if err = os.WriteFile(still, data, 0644); err != nil {
		return err
	}
	machine, err := tool.Output("uname", "-m")
	if err != nil {
		return err
	}
	argv := []string{"--sdk", "macosx", "swift", "-target", strings.TrimSpace(string(machine)) + "-apple-macos26.0", tool.Path("Tools/encode-preview-avatar.swift"), video}
	for i, frame := range frames {
		duration := 3
		if i == 0 {
			duration = 170
		}
		argv = append(argv, fmt.Sprintf("%d:%s", duration, frame))
	}
	// iOSビルドのSDKROOTを引き継がない。AVAssetWriterの既存APIを使うためmacOS 26を対象にする。
	cmd := exec.Command("xcrun", argv...)
	for _, env := range os.Environ() {
		if !strings.HasPrefix(env, "SDKROOT=") {
			cmd.Env = append(cmd.Env, env)
		}
	}
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	cmd.Stdin = os.Stdin
	return cmd.Run()
}
