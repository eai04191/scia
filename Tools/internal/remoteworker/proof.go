package remoteworker

import (
	"os"
	"path/filepath"
	"regexp"
)

// proofProfile は、信用しない中身を扱うコマンドに許すこと。通信とテストに要るOSの機能は使わせ、ホームの下は、その依頼の作業コピーと、専用のホームと、一時フォルダーのほかを読み書きさせない。作業コピーの隣に置いた、受け取った中身も書き換えさせない。
// launchdへの登録や、ほかのプロセスへのシグナルも通さない。sandboxの外で別のコマンドを走らせることができるため。
// 作業コピーのフォルダーそのものは、動かすことも消すこともできない。シンボリックリンクに替えられると、次に作業コピーを更新するときに、リンクの先を触ることになる。
// 個別の操作（file-read-data）の拒否は、file-read*の許可では打ち消せないので、両方を書く。
const proofProfile = `(version 1)
(deny default)
(allow process-exec* process-fork process-info* sysctl* system* pseudo-tty)
(allow signal (target same-sandbox))
(allow mach* ipc* iokit* user-preference* network* distributed-notification-post)
(allow file-read* file-test-existence file-map-executable file-ioctl)
(deny file-read-data (subpath "/Users") (subpath "/Volumes"))
(allow file-write* (subpath "/private/var/folders") (subpath "/private/tmp") (subpath "/dev"))
(deny file-write* (subpath (param "PROJECT")))
(allow file-read-data (path-ancestors (param "COPY")))
(allow file-read* file-read-data file-write* (subpath (param "COPY")) (subpath (param "HOME")) (subpath (param "TEMPORARY")))
(deny file-write* (literal (param "COPY")))`

// confine は、コマンドを、copyとhomeとtemporaryのほかのホームの下に触れないsandboxの中で走らせる形にする。環境変数は、sandboxに入ってから設定する。外で設定すると、PATHなどで、sandboxに入る前に走るものを変えられる。
func confine(copy, home, temporary string, environment, command []string) []string {
	words := []string{"/usr/bin/sandbox-exec", "-D", "PROJECT=" + filepath.Dir(copy), "-D", "COPY=" + copy, "-D", "HOME=" + home, "-D", "TEMPORARY=" + temporary, "-p", proofProfile, "/usr/bin/env"}
	words = append(words, environment...)
	words = append(words, "HOME="+home, "CFFIXED_USER_HOME="+home, "TMPDIR="+temporary)
	return append(words, command...)
}

var assignment = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_]*=`)

// proofCommand は、頼まれたコマンドを、sandboxの中で走らせる形にする。
func (w *worker) proofCommand(requested, command []string) ([]string, error) {
	project := filepath.Dir(w.copy.root)
	home, temporary := filepath.Join(project, "home"), filepath.Join(project, "tmp")
	for _, dir := range []string{home, temporary} {
		if err := os.MkdirAll(dir, 0755); err != nil {
			return nil, err
		}
	}
	var environment []string
	for _, value := range requested {
		if assignment.MatchString(value) {
			environment = append(environment, value)
		}
	}
	return confine(w.copy.root, home, temporary, environment, command), nil
}
