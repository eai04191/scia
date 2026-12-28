package testdispatch

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"slices"
	"strings"
	"time"
)

const (
	// 受け取る速さがこれを下回ったら、別のMacとの通信が遅いことを出す
	slowBytesPerSecond = 5 << 20
	// 小さなものは、固める時間のほうが長く、通信の速さが分からない
	measurableSize = 10 << 20
)

// Sciaの作業ツリーで、受け取ったものを、全部がそろうまで置くフォルダー
const incomingParent = "DerivedData"

// arrival は、別のMacから届いている途中のファイル。
type arrival struct {
	paths []string
	// 手元に置いたもの。あとに頼んだビルドの結果があれば、届いても置かない
	placed  []string
	writer  *io.PipeWriter
	done    chan error
	started time.Time
	size    int64
}

// receiveFiles は、続けて届くpathsを展開し、全部がそろってからplaceで手元に置く。placeは、置いたもののパスを返す。
func (j *job) receiveFiles(ctx context.Context, paths []string, place func(temporary string, paths []string) ([]string, error)) *arrival {
	reader, writer := io.Pipe()
	a := &arrival{paths: paths, writer: writer, done: make(chan error, 1), started: time.Now()}
	go func() {
		a.done <- j.extract(ctx, reader, paths, func(temporary string) (err error) {
			a.placed, err = place(temporary, paths)
			return err
		})
	}()
	return a
}
func (j *job) extract(ctx context.Context, reader *io.PipeReader, paths []string, place func(temporary string) error) error {
	// 入れ替えるだけで済むよう、置き先と同じボリュームに展開する。作業ツリーの中身として送られないよう、.gitignoreの対象の隣に置く。
	dir := filepath.Dir(paths[0])
	if !j.snapshot.foreign {
		dir = incomingParent
	}
	parent, prefix := filepath.Join(j.snapshot.root, dir), ".incoming-"
	removeAbandoned(parent, prefix)
	temporary := filepath.Join(parent, prefix+j.request.ID)
	defer os.RemoveAll(temporary)
	if err := remotejob.Extract(ctx, reader, temporary); err != nil {
		reader.CloseWithError(err)
		return err
	}
	// tarは、終わりのブロックを読んだところで終わる。
	if _, err := io.Copy(io.Discard, reader); err != nil {
		return err
	}
	return place(temporary)
}

// add は、届いたフレームを展開に渡す。
func (a *arrival) add(data []byte) error {
	a.size += int64(len(data))
	_, err := a.writer.Write(data)
	return err
}

// finish は、全部届いたあと、手元に置き終わるのを待つ。
func (a *arrival) finish() error {
	a.writer.Close()
	return <-a.done
}

// abandon は、途中で届かなくなったものを捨てる。
func (a *arrival) abandon() {
	a.writer.CloseWithError(io.ErrUnexpectedEOF)
	<-a.done
}

// reportSlowness は、受け取るのが遅ければ、通信が中継を通っているかを確かめるコマンドを出す。
func (d *dispatcher) reportSlowness(a *arrival) {
	speed := float64(a.size) / time.Since(a.started).Seconds()
	if a.size < measurableSize || speed >= slowBytesPerSecond {
		return
	}
	_, address, found := strings.Cut(d.conf.host, "@")
	if !found {
		address = d.conf.host
	}
	fmt.Fprintf(d.stderr, "別のMacとの通信が遅くなっています（毎秒%.1fMB）。/Applications/Tailscale.app/Contents/MacOS/Tailscale ping %s で確かめられます（直接つながっていればvia <アドレス>、中継を通っていればvia DERPと出ます）\n", speed/(1<<20), address)
}

// placeOutput は、コマンドが作ったものを、手元の同じパスのものと入れ替える。
func (j *job) placeOutput(temporary string, paths []string) ([]string, error) {
	return paths, remotejob.Place(temporary, j.snapshot.root, paths)
}

// lockProducts は、この依頼と同じところに書くほかのビルドの結果を、unlockを呼ぶまで待たせる。
func (d *dispatcher) lockProducts(j *job) (unlock func(), err error) {
	var places []string
	for _, path := range j.request.Products {
		derivedData, _, found := strings.Cut(path, "/Build/Products/")
		if !found {
			derivedData = filepath.Dir(derivedData)
		}
		places = append(places, derivedData)
	}
	// 2つの依頼が、相手の持つ場所を待ち合わないよう、同じ順に取る。
	slices.Sort(places)
	var locks []*os.File
	unlock = func() {
		for _, lock := range locks {
			lock.Close()
		}
	}
	for _, place := range slices.Compact(places) {
		lock, err := remotejob.LockProducts(d.ctx, filepath.Join(j.snapshot.root, place), d.stderr)
		if err != nil {
			unlock()
			return nil, err
		}
		locks = append(locks, lock)
	}
	return unlock, nil
}

// placeProducts は、ビルドの結果を手元に置き、置いたもののパスを返す。先に頼んだビルドがあとから終わっても、あとに頼んだビルドの結果は置き換えない。
func (d *dispatcher) placeProducts(j *job, temporary string, paths []string) ([]string, error) {
	unlock, err := d.lockProducts(j)
	if err != nil {
		return nil, err
	}
	defer unlock()
	// 更新日時を頼んだ時刻にしておき、どちらがあとに頼んだものかを見分ける。
	replaced := func(path string) bool {
		info, err := os.Stat(filepath.Join(j.snapshot.root, path))
		return err == nil && info.ModTime().After(j.requested)
	}
	if i := slices.IndexFunc(paths, replaced); i >= 0 && j.routed {
		// 続けて手元で走らせるコマンドに、ほかの依頼のビルドを使わせない。
		return nil, fmt.Errorf("error: 同じworktreeであとに頼んだビルドの結果があるので、続けられません。もう一度走らせてください: %s", filepath.Join(j.snapshot.root, paths[i]))
	}
	var placed []string
	for _, path := range paths {
		target := filepath.Join(j.snapshot.root, path)
		if replaced(path) {
			fmt.Fprintf(d.stderr, "あとに頼んだビルドの結果があるので、置き換えません: %s\n", target)
			continue
		}
		if err := remotejob.Place(temporary, j.snapshot.root, []string{path}); err != nil {
			return placed, err
		}
		if err := os.Chtimes(target, j.requested, j.requested); err != nil {
			return placed, err
		}
		placed = append(placed, path)
	}
	return placed, nil
}

// dateProducts は、startedに始めてこのMacで走らせたビルドの結果の更新日時を、受け取ったものと同じく、頼まれた時刻にする。
func (j *job) dateProducts(started time.Time, passed bool) error {
	paths, err := remotejob.Products(j.snapshot.root, append(slices.Clone(j.request.Products), j.built...))
	if err != nil {
		return err
	}
	for _, path := range paths {
		path = filepath.Join(j.snapshot.root, path)
		// 落ちた回が書き換えなかったものは、前の依頼の結果のまま。
		if info, err := os.Stat(path); err != nil {
			return err
		} else if !passed && info.ModTime().Before(started) {
			continue
		}
		if err := os.Chtimes(path, j.requested, j.requested); err != nil {
			return err
		}
	}
	return nil
}

// forgetTestFiles は、前の回のテストが書いたファイルを、この回のものと取り違えないように消す。
func (j *job) forgetTestFiles() error {
	if j.request.TestApp == "" {
		return nil
	}
	return os.RemoveAll(filepath.Join(j.snapshot.root, remotejob.TestFiles))
}

// reportReceived は、受け取って置いたものの場所を出す。
func (d *dispatcher) reportReceived(j *job, placed []string) {
	for _, path := range placed {
		if path == remotejob.TestFiles {
			fmt.Fprintf(d.stderr, "テストがアプリの一時フォルダーに書いたファイルは%sに受け取りました\n", filepath.Join(j.snapshot.root, path))
		} else if filepath.Ext(path) == ".app" || path == "DerivedData/checked" {
			fmt.Fprintf(d.stderr, "アプリを受け取りました: %s\n", filepath.Join(j.snapshot.root, path))
		}
	}
}

// checkReceived は、頼んだものが届いたかを確かめる。届いていなければ、コマンドが通っていても失敗にする。
func (d *dispatcher) checkReceived(j *job, received []string) error {
	for _, pattern := range slices.Concat(j.request.Output, j.request.Products) {
		if slices.ContainsFunc(received, func(path string) bool { return remotejob.Match(pattern, path) }) {
			continue
		}
		err := fmt.Errorf("error: 受け取るものが作られていません: %s", pattern)
		if len(j.stamps) == 0 {
			return err
		}
		// 検証の結果は出ている。
		fmt.Fprintln(d.stderr, err)
	}
	return nil
}
