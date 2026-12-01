// Config/app-info.jsonからTools/generate-app-info.pyで書き出す。直接編集しない。

/// 使う人に見える文言に入れるアプリの名前。ホーム画面の名前（`project.yml`の`SCIA_DISPLAY_NAME`）は宣伝の動画を撮るビルドで変えるため、そちらは読まない。
public enum AppName {
    public static let display = "Scia"
}
