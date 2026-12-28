package remotejob

import (
	"bytes"
	"context"
	"crypto/rand"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"slices"
	"strings"
	"time"
)

// IgnoredOutputs は、.gitignoreになくても送らず、作業コピーを更新するときにも残す、ビルドの結果。
var IgnoredOutputs = []string{".build/", ".swiftpm/", "DerivedData/", ".DS_Store"}

// ExcludePattern は、パスを、そのパスだけに一致する.gitignoreの書き方にする。
func ExcludePattern(path string) string {
	return "/" + strings.NewReplacer(`\`, `\\`, "*", `\*`, "?", `\?`, "[", `\[`, " ", `\ `).Replace(filepath.Clean(path))
}

// Match は、パスが、パスかglobのpatternに一致するかを返す。
func Match(pattern, path string) bool {
	matched, err := filepath.Match(pattern, path)
	return pattern == path || (err == nil && matched)
}

// Expand は、rootから見たパスかglobのpatternsに一致するもののうち、あるもののパスを返す。
func Expand(root string, patterns []string) ([]string, error) {
	var paths []string
	for _, pattern := range patterns {
		if _, err := os.Lstat(filepath.Join(root, pattern)); err == nil {
			paths = append(paths, pattern)
			continue
		}
		found, err := filepath.Glob(filepath.Join(root, pattern))
		if err != nil {
			return nil, err
		}
		for _, path := range found {
			relative, err := filepath.Rel(root, path)
			if err != nil {
				return nil, err
			}
			paths = append(paths, relative)
		}
	}
	return paths, nil
}

// アプリとテストのバンドルの、Info.plistの場所。iOSとmacOSで違う
var infoPlists = []string{"Info.plist", "Contents/Info.plist"}

func isBundle(path string) bool {
	return slices.Contains([]string{".app", ".appex", ".xctest"}, filepath.Ext(path))
}

// Products は、rootから見たpatternsに一致するビルドの結果のうち、アプリとテストを動かすのに要るもののパスを返す。ForgetBundlesのあとに作り直されなかったアプリとテストは返さない。
func Products(root string, patterns []string) ([]string, error) {
	paths, err := Expand(root, patterns)
	return slices.DeleteFunc(paths, func(path string) bool {
		if !isBundle(path) {
			return slices.Contains([]string{".o", ".swiftmodule"}, filepath.Ext(path))
		}
		return !slices.ContainsFunc(infoPlists, func(name string) bool {
			_, err := os.Stat(filepath.Join(root, path, name))
			return err == nil
		})
	}), err
}

// ForgetBundles は、rootから見たpatternsに一致するアプリとテストのうち、続けて走らせるビルドが作り直したものだけを、Productsが返すようにする。
// Info.plistを消すと、ビルドはそのバンドルを作るときにだけInfo.plistを書いて署名する。バンドルごと消すと、コンパイルの要らないビルドでも18秒延びる。
func ForgetBundles(root string, patterns []string) error {
	paths, err := Expand(root, patterns)
	if err != nil {
		return err
	}
	for _, path := range paths {
		if !isBundle(path) {
			continue
		}
		for _, name := range infoPlists {
			if err := os.RemoveAll(filepath.Join(root, path, name)); err != nil {
				return err
			}
		}
	}
	return nil
}

// LockProducts は、derivedDataにあるビルドの結果を書き換える間、同じところに書くほかの回を待たせる。
func LockProducts(ctx context.Context, derivedData string, notice io.Writer) (*os.File, error) {
	if err := os.MkdirAll(derivedData, 0755); err != nil {
		return nil, err
	}
	path := filepath.Join(derivedData, ".products.lock")
	lock, err := tool.Lock(ctx, path, time.Second)
	if tool.Code(err) != 75 {
		return lock, err
	}
	fmt.Fprintln(notice, "同じ場所に書くビルドがこのMacで走っているので、終わるのを待ちます")
	return tool.Lock(ctx, path, -1)
}

// Archive は、rootから見たpathsを、固めてwriterに書く。pathsがシンボリックリンクなら、その先の中身を固める。SwiftPMの.build/releaseは、ビルドの結果のフォルダーへのリンクになっている。
func Archive(ctx context.Context, writer io.Writer, root string, paths []string) error {
	// 圧縮を強くすると、送る時間が減る分より、固める時間が延びる分のほうが長くなる。
	args := []string{"-c", "-H", "--gzip", "--options", "gzip:compression-level=1", "--no-xattrs", "--no-mac-metadata", "-C", root, "--"}
	for _, path := range paths {
		// @で始まる引数は、アーカイブのファイル名として読まれる。
		args = append(args, "./"+path)
	}
	return tar(ctx, nil, writer, args...)
}

// Extract は、Archiveが固めたものを、temporaryに展開する。
func Extract(ctx context.Context, reader io.Reader, temporary string) error {
	if err := os.MkdirAll(temporary, 0755); err != nil {
		return err
	}
	return tar(ctx, reader, nil, "-x", "-C", temporary)
}

// Place は、Extractがtemporaryに展開したpathsを、rootの同じパスのものと入れ替える。temporaryは、rootと同じボリュームに置いておく。前にあったものはtemporaryに移すので、あとで消す。
func Place(temporary, root string, paths []string) error {
	replaced := filepath.Join(temporary, ".replaced")
	if err := os.MkdirAll(replaced, 0755); err != nil {
		return err
	}
	for _, path := range paths {
		target := filepath.Join(root, path)
		if err := os.MkdirAll(filepath.Dir(target), 0755); err != nil {
			return err
		}
		// 消し終わるのを待つと、その間はどちらもない。
		if err := os.Rename(target, filepath.Join(replaced, rand.Text())); err != nil && !os.IsNotExist(err) {
			return err
		}
		if err := os.Rename(filepath.Join(temporary, path), target); err != nil {
			return err
		}
	}
	return nil
}
func tar(ctx context.Context, stdin io.Reader, stdout io.Writer, args ...string) error {
	cmd := exec.Command("tar", args...)
	cmd.Stdin, cmd.Stdout = stdin, stdout
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := tool.WaitContext(ctx, cmd); err != nil {
		return fmt.Errorf("tar: %w: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

// Stream は、届いたフレームを順に読むio.Reader。空のフレームで終わる。読み終える前にやめても、残りのフレームを読み捨てるので、次のフレームを受け取れる。
type Stream struct {
	*io.PipeReader
	done chan struct{}
}

func NewStream(ctx context.Context, frames <-chan []byte) Stream {
	reader, writer := io.Pipe()
	s := Stream{reader, make(chan struct{})}
	go func() {
		defer close(s.done)
		for {
			select {
			case data := <-frames:
				if len(data) == 0 {
					writer.Close()
					return
				}
				_, _ = writer.Write(data)
			case <-ctx.Done():
				writer.CloseWithError(context.Cause(ctx))
				return
			}
		}
	}()
	return s
}

// Close は、残りのフレームを読み捨てて、終わりのフレームが届くのを待つ。
func (s Stream) Close() error {
	s.CloseWithError(io.ErrClosedPipe)
	<-s.done
	return nil
}
