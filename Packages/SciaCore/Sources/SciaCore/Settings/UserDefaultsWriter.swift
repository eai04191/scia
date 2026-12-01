/// UserDefaultsに直接書く型が宣言する。`make lint`の`user_defaults_write_outside_writer`は、宣言していない型の中で書くと落とす。
/// 使う人が選んだ設定は保存先のドキュメントに書く（docs/settings-storage.md）。宣言するのは、その保存先と、docsの「対象」が外した、アプリが保持しておくだけの値を書く型だけにする。
public protocol UserDefaultsWriter {}
