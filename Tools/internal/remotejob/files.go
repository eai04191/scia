package remotejob

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"scia.tools/internal/tool"
	"strings"
)

// IgnoredOutputs は、.gitignoreになくても送らず、作業コピーを更新するときにも残す、ビルドの結果。
var IgnoredOutputs = []string{".build/", ".swiftpm/", "DerivedData/", ".DS_Store"}

// ExcludePattern は、パスを、そのパスだけに一致する.gitignoreの書き方にする。
func ExcludePattern(path string) string {
	return "/" + strings.NewReplacer(`\`, `\\`, "*", `\*`, "?", `\?`, "[", `\[`, " ", `\ `).Replace(filepath.Clean(path))
}

// Archive は、rootから見たpathsを、tarにしてwriterに書く。
func Archive(ctx context.Context, writer io.Writer, root string, paths []string) error {
	args := []string{"-c", "--no-xattrs", "--no-mac-metadata", "-C", root, "--"}
	for _, path := range paths {
		// @で始まる引数は、アーカイブのファイル名として読まれる。
		args = append(args, "./"+path)
	}
	return tar(ctx, nil, writer, args...)
}

// Receive は、Archiveのtarを展開し、全部がそろってから、rootのpathsと入れ替える。temporaryは、rootと同じボリュームにある、展開に使うフォルダー。
func Receive(ctx context.Context, reader io.Reader, root, temporary string, paths []string) error {
	if err := os.MkdirAll(temporary, 0755); err != nil {
		return err
	}
	defer os.RemoveAll(temporary)
	if err := tar(ctx, reader, nil, "-x", "-C", temporary); err != nil {
		return err
	}
	for _, path := range paths {
		target := filepath.Join(root, path)
		if err := os.RemoveAll(target); err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(target), 0755); err != nil {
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
