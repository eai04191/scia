package remoteworker

import (
	"context"
	"crypto/sha256"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/simcache"
	"scia.tools/internal/symbols"
	"scia.tools/internal/tool"
	"slices"
	"syscall"
	"time"
)

const (
	// 1つの作業コピーに残すビルドの結果の上限。作業コピーの更新は.gitignoreの対象を残すので、消さない限り溜まり続ける。
	buildOutputLimit = 8 << 30
	// ほかのプロジェクトの作業コピーでの上限。SciaCoreの複製のテストをビルドすると、1GBあまり使う。
	projectOutputLimit = 2 << 30
	// 走らせる前に空けておく大きさ。空の作業コピーでアプリとテストをビルドすると、5GBほど使う。
	minimumFree = 10 << 30
	// 共有するコンパイルのキャッシュの上限。超えると、使っている中身を新しい世代に移し始め、それも超えたら古い世代を消すので、ディスクではこの2倍まで使う。1回のビルドの分は0.6GBほど
	cacheLimit = "3G"
	// ほかのプロジェクトの作業コピーを、枠ごとに残す数
	projectLimit = 2
	// 作業コピーの大きさを測るのに1秒あまりかかり、その間は枠が空かない。回のたびには測らない。
	tidyInterval = time.Hour
)

// project は、Sciaのリポジトリでない中身の作業コピーを置くフォルダーを返す。枠と、手元の場所ごとに分ける。
func (w *worker) project(slot string) string {
	source := w.request.Source
	return filepath.Join(w.projects(slot), fmt.Sprintf("%s-%x", filepath.Base(source), sha256.Sum256([]byte(source)))[:len(filepath.Base(source))+9])
}
func (w *worker) projects(slot string) string { return w.base(slot + ".projects") }

// buildOutputs は、作業コピーにあるビルドの結果のフォルダーを返す。途中がシンボリックリンクで、作業コピーの外にあるものは含めない。
func buildOutputs(root string) []string {
	var paths []string
	root, err := filepath.EvalSymlinks(root)
	if err != nil {
		return nil
	}
	for _, pattern := range []string{"DerivedData", ".build", "Packages/*/.build", "Tools/*/.build"} {
		found, _ := filepath.Glob(filepath.Join(root, pattern))
		for _, path := range found {
			if parent, err := filepath.EvalSymlinks(filepath.Dir(path)); err == nil && parent == filepath.Dir(path) {
				paths = append(paths, path)
			}
		}
	}
	return paths
}

// trim は、作業コピーのビルドの結果が合わせてlimit以上なら、limitの半分に収まるまで消す。
func trim(root string, limit int64) error {
	type item struct {
		path string
		size int64
	}
	var items []item
	var total int64
	for _, path := range buildOutputs(root) {
		size, err := simcache.DiskUsage(path)
		if err != nil {
			return err
		}
		items = append(items, item{path, size})
		total += size
	}
	if total < limit {
		return nil
	}
	for _, item := range items {
		if total < limit/2 {
			break
		}
		if err := os.RemoveAll(item.path); err != nil {
			return err
		}
		total -= item.size
	}
	return nil
}

func modified(entry fs.DirEntry) time.Time {
	info, err := entry.Info()
	if err != nil {
		return time.Time{}
	}
	return info.ModTime()
}

// prune は、keepより長く更新されていない項目を消す。
func prune(dir string, keep time.Duration) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		if time.Since(modified(e)) >= keep {
			_ = os.RemoveAll(filepath.Join(dir, e.Name()))
		}
	}
}

// pruneProjects は、枠の、ほかのプロジェクトの作業コピーを、新しく使ったものからprojectLimitだけ残す。
func pruneProjects(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	slices.SortFunc(entries, func(a, b fs.DirEntry) int { return modified(b).Compare(modified(a)) })
	for i, e := range entries {
		if i >= projectLimit {
			_ = os.RemoveAll(filepath.Join(dir, e.Name()))
		}
	}
}

// tidy は、結果を返したあと、枠のロックを持ったまま片付ける。
func (w *worker) tidy() {
	if err := w.symbols.Keep(); err != nil {
		w.note(err)
	}
	var limit int64 = buildOutputLimit
	if w.request.Foreign {
		limit = projectOutputLimit
		_ = os.Chtimes(w.project(w.slot.name), time.Now(), time.Now())
		pruneProjects(w.projects(w.slot.name))
	}
	state := w.slotState(*w.slot)
	if time.Since(state.Tidied) < tidyInterval {
		return
	}
	state.Tidied = time.Now()
	_ = w.saveSlotState(*w.slot, state)
	const day = 24 * time.Hour
	prune(w.base("logs"), 8*day)
	prune(w.base("results"), 8*day)
	prune(w.base("apps"), 2*day)
	prune(w.base("workers"), 8*day)
	_ = trim(w.copy.root, limit)
}

// reserveSymbols は、手元に返したアプリを、Tools/run lldbで調べるためのデバッグ情報を残すことにする。残すのはtidyの中で、残し終えるまで、次の回に作業コピーのビルドの結果を書き換えさせない。
func (w *worker) reserveSymbols() {
	var apps []string
	for _, product := range w.products {
		path := filepath.Join(w.copy.root, product)
		if filepath.Ext(path) == ".app" {
			apps = append(apps, path)
			continue
		}
		// make checkなどは、アプリを入れたフォルダーを返す。
		found, _ := filepath.Glob(filepath.Join(path, "*.app"))
		apps = append(apps, found...)
	}
	var err error
	if w.symbols, err = symbols.Reserve(apps); err != nil {
		w.note(err)
	}
}

// note は、結果を返したあとに起きたことを、別のMacに残る記録に書き足す。
func (w *worker) note(err error) {
	log, openErr := os.OpenFile(w.log, os.O_APPEND|os.O_WRONLY, 0)
	if openErr != nil {
		return
	}
	defer log.Close()
	fmt.Fprintln(log, err)
}

func freeSpace(path string) (int64, error) {
	var stat syscall.Statfs_t
	if err := syscall.Statfs(path, &stat); err != nil {
		return 0, err
	}
	return int64(stat.Bavail) * int64(stat.Bsize), nil
}

// ensureSpace は、空きが足りなければ、使っていない作業コピーのビルドの結果とほかのプロジェクトの作業コピーを、長く使っていない枠から消す。mainへの取り込みの作業コピーは最後にする。
func (w *worker) ensureSpace(minimum int64) error {
	enough := func() bool {
		free, err := freeSpace(w.home)
		return err != nil || free >= minimum
	}
	if enough() {
		return nil
	}
	// mainを取り込んでいないbranchの入口が受け取れなかったアプリ。ビルドしたばかりのものは、まだ受け取っている途中かもしれない。
	prune(w.base("apps"), time.Hour)
	prune(w.base("symbols"), time.Hour)
	// 枠のロックを取れる間だけ、その作業コピーに触れる。
	type idle struct{ lock, root, projects string }
	var copies []idle
	slots := allSlots(w.request.Sims)
	slices.SortStableFunc(slots, func(a, b slot) int { return w.slotState(a).Used.Compare(w.slotState(b).Used) })
	for _, s := range slots {
		root := w.base(s.name)
		if s.kind == remotejob.SlotDevice {
			root = w.base(fmt.Sprintf("tree-%d", s.number))
		}
		if s.name != w.slot.name {
			copies = append(copies, idle{s.name, root, w.projects(s.name)})
		}
	}
	copies = append(copies, idle{lock: "tree-queue", root: w.base("tree-queue")})
	for _, c := range copies {
		if enough() {
			return nil
		}
		lock, err := tool.Lock(context.Background(), w.base(c.lock+".lock"), 0)
		if err != nil {
			continue
		}
		for _, path := range append(buildOutputs(c.root), c.projects) {
			_ = os.RemoveAll(path)
		}
		lock.Close()
	}
	if enough() {
		return nil
	}
	free, err := freeSpace(w.home)
	if err != nil {
		return err
	}
	return fmt.Errorf("ディスクの空きが%dGBしかありません", free>>30)
}
