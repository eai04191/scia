package remoteworker

import (
	"fmt"
	"os"
	"path/filepath"
	"scia.tools/internal/simcache"
)

const derivedDataLimit = 6 << 30

// prepare()のrsyncは.gitignoreの対象を残すので、DerivedDataは消さない限り溜まり続ける。
func (w *worker) trimDerivedData(limit int64) error {
	path := filepath.Join(w.work, "DerivedData")
	size, err := simcache.DiskUsage(path)
	if err != nil {
		return err
	}
	if size < limit {
		return nil
	}
	fmt.Printf("%s のDerivedDataが%dMBあるので消します\n", filepath.Base(w.work), size>>20)
	return os.RemoveAll(path)
}
