// Package remotejob は、手元の入口（testdispatch）と、別のMacで動くworker（remoteworker）が、1本のsshの標準入出力でやり取りする形を決める。
// workerは入口と同じソースからビルドして送るので、形を変えても、違う形を話す相手とはつながらない。
package remotejob

import (
	"bufio"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"os/exec"
	"strings"
	"sync"
	"time"
)

type Kind byte

const (
	// 手元から別のMacへ
	KindRequest Kind = 'r'
	// 待っている間に変わった、使ってよい枠
	KindSlots Kind = 's'
	// gitのpackの一部。空なら終わり
	KindPack   Kind = 'p'
	KindAlive  Kind = 'h'
	KindCancel Kind = 'c'

	// どちらの向きにも送る。.gitignoreの対象を運ぶtarの一部。空なら終わり
	KindFiles Kind = 'f'

	// 別のMacから手元へ
	KindEvent  Kind = 'j'
	KindStdout Kind = 'o'
	KindStderr Kind = 'e'
	// コマンドが書き換えたファイルの差分の一部
	KindPatch Kind = 'd'
)

const (
	// 結果が出ていないことを表す終了コード。コマンドの終了コードはそのまま返す。
	ExitUnreachable = 69
	// 空きが足りない、端末が起動しないなど、別のMacの側の都合で走らせられなかった
	ExitRemoteFault = 70
	// 枠が空いていないか、貸し出しを止めている
	ExitBusy = 75
	// workerが、手元との接続を失って終わった
	ExitLost    = 98
	ExitTimeout = 124
)

const (
	AliveInterval = 5 * time.Second
	// これだけ何も届かなければ、手元がいなくなったとみなして回を止める。手元のsshがあきらめる30秒より長くすると、再接続した依頼と同時に走る。
	AliveLimit = 30 * time.Second
)

// 枠の種類。Deviceは端末が付いた枠、Quickは短いもの専用の枠。
const (
	SlotDevice = "device"
	SlotQuick  = "quick"
)

// SimArgument は、Commandの中で、借りた端末の名前に置き換える文字列。
const SimArgument = "{sim}"

// 出力の返し方
const (
	// 走りながら、出力をそのまま返す
	ReportStream = ""
	// 終わってから、落ちたところを選んで返す
	ReportSummary = "summary"
	// SciaCoreのテストの出力から、落ちたテストと理由を選んで返す
	ReportCore = "core"
)

type Request struct {
	ID      string   `json:"id"`
	Command []string `json:"command"`
	// 送った中身のいちばん上から見た、走らせる場所
	Dir string   `json:"dir,omitempty"`
	Env []string `json:"env,omitempty"`
	// 標準出力と標準エラー出力が同じ場所を指しているか
	Merged bool   `json:"merged,omitempty"`
	Report string `json:"report,omitempty"`
	// かかった時間を記録する名前
	Step string `json:"step,omitempty"`
	// 中身と一緒に送る、.gitignoreの対象のパス。走り終えたら作業コピーから消す
	Include []string `json:"include,omitempty"`
	// コマンドが作る、.gitignoreの対象のパスかglob。走らせる前に消しておき、作られたものを返す
	Output []string `json:"output,omitempty"`
	// ビルドが通ったら返す、ビルドの結果のパスかglob。差分ビルドに使うので、走らせる前に消さず、作り直されたかをForgetBundlesで見分ける
	Products []string `json:"products,omitempty"`
	// Productsと一緒に、テストもビルドする
	Tests bool `json:"tests,omitempty"`
	// 端末で走るテストのアプリのbundle ID。アプリの一時フォルダーに、この回に書かれたファイルを、TestFilesに入れて返す
	TestApp string `json:"testApp,omitempty"`
	// ビルドが書いたインデックスを読むので、コンパイルキャッシュを使わせない
	ReadsIndex bool `json:"readsIndex,omitempty"`
	// 前の依頼が残したビルドを、ビルドせずに使うことのあるコマンド
	ReusesBuild bool `json:"reusesBuild,omitempty"`
	// 中身を信用しない。資格情報とほかの作業コピーを読めないsandboxの中で走らせる
	Proof bool `json:"proof,omitempty"`

	Tree string `json:"tree"`
	// 手元の、送った中身のいちばん上のパス。同じ場所からの依頼には、前に使った作業コピーを優先して使う
	Source string `json:"source"`
	// Sciaのリポジトリでない中身。作業コピーをSciaのものと分ける
	Foreign bool   `json:"foreign,omitempty"`
	Team    string `json:"team,omitempty"`
	Branch  string `json:"branch,omitempty"`
	Commit  string `json:"commit,omitempty"`

	Sims   []string `json:"sims"`
	Slots  []string `json:"slots"`
	Device bool     `json:"device,omitempty"`
	// mainへの取り込み。専用の作業コピーで走らせる
	Queue  bool `json:"queue,omitempty"`
	NoWait bool `json:"noWait,omitempty"`
	// 接続が切れた回のID。先に止める
	Supersedes string        `json:"supersedes,omitempty"`
	Limit      time.Duration `json:"limit"`
}

// TestFiles は、テストが書いたファイルを入れるフォルダー。
const TestFiles = "DerivedData/test-files"

type EventName string

const (
	EventHello EventName = "hello"
	// 待たない依頼で、枠が空いていなかった
	EventBusy     EventName = "busy"
	EventRefused  EventName = "refused"
	EventAccepted EventName = "accepted"
	// 送った中身のうち、Treesにないものを送るよう頼む
	EventNeed EventName = "need"
	// Includeの中身を送るよう頼む
	EventInclude EventName = "include"
	// 続けて、頼まれたOutputか、Productsの中身を送る
	EventOutput   EventName = "output"
	EventProducts EventName = "products"
	EventStep     EventName = "step"
	EventDone     EventName = "done"
	// sandboxの中の頼んだ側へ。手元の枠を取ったので、自分で走らせてよい
	EventLocal EventName = "local"
)

type Event struct {
	Name EventName `json:"name"`
	// hello
	Xcode string `json:"xcode,omitempty"`
	// accepted
	Slot string `json:"slot,omitempty"`
	// 端末の名前、機種、OSのバージョン
	Sim string `json:"sim,omitempty"`
	// need
	Trees []string `json:"trees,omitempty"`
	// output、products。続けて送るもの
	Output []string `json:"output,omitempty"`
	// refused、step、done（走らせられなかった理由）
	Text string `json:"text,omitempty"`
	// done
	Code int `json:"code,omitempty"`
	// ~/scia/results/<ID>に、落ちた回の記録がある
	Results bool `json:"results,omitempty"`
	// 書き換わったファイルの数。落ちた回では、数だけを伝える
	Changed int `json:"changed,omitempty"`
}

const maximumFrame = 16 << 20

type Conn struct {
	reader *bufio.Reader
	mutex  sync.Mutex
	writer io.Writer
}

func NewConn(reader io.Reader, writer io.Writer) *Conn {
	return &Conn{reader: bufio.NewReader(reader), writer: writer}
}
func (c *Conn) Send(kind Kind, payload []byte) error {
	frame := make([]byte, 5, 5+len(payload))
	frame[0] = byte(kind)
	binary.BigEndian.PutUint32(frame[1:], uint32(len(payload)))
	c.mutex.Lock()
	defer c.mutex.Unlock()
	_, err := c.writer.Write(append(frame, payload...))
	return err
}
func (c *Conn) SendJSON(kind Kind, value any) error {
	data, err := json.Marshal(value)
	if err != nil {
		return err
	}
	return c.Send(kind, data)
}
func (c *Conn) Receive() (Kind, []byte, error) {
	var header [5]byte
	if _, err := io.ReadFull(c.reader, header[:]); err != nil {
		return 0, nil, err
	}
	size := binary.BigEndian.Uint32(header[1:])
	if size > maximumFrame {
		return 0, nil, fmt.Errorf("invalid frame: %q", header)
	}
	payload := make([]byte, size)
	if _, err := io.ReadFull(c.reader, payload); err != nil {
		return 0, nil, err
	}
	return Kind(header[0]), payload, nil
}

// Writer は、書いたものをkindのフレームで送るio.Writer。
func (c *Conn) Writer(kind Kind) io.Writer { return frameWriter{c, kind} }

type frameWriter struct {
	conn *Conn
	kind Kind
}

func (w frameWriter) Write(data []byte) (int, error) {
	const chunk = 64 << 10
	for start := 0; start < len(data); start += chunk {
		if err := w.conn.Send(w.kind, data[start:min(start+chunk, len(data))]); err != nil {
			return start, err
		}
	}
	return len(data), nil
}

// XcodeBuild は、このMacで選ばれているXcodeのビルド番号を返す。
func XcodeBuild() string {
	data, err := exec.Command("xcodebuild", "-version").Output()
	if err != nil {
		return ""
	}
	_, build, _ := strings.Cut(string(data), "Build version ")
	return strings.TrimSpace(build)
}
