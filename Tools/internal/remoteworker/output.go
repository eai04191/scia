package remoteworker

import (
	"bytes"
	"os"
	"scia.tools/internal/remotejob"
	"sync"
	"time"
)

// output は、このプロセスと、起動したコマンドの標準出力と標準エラー出力を、行ごとにフレームに入れて手元へ送る。
type output struct {
	conn    *remotejob.Conn
	writers []*os.File
	relays  sync.WaitGroup

	mutex sync.Mutex
	last  time.Time
	log   *os.File
	// 作業コピーの場所と、手元の場所
	from, to []byte
}

func redirect(w *worker) (*output, error) {
	o := &output{conn: w.conn, last: time.Now()}
	for _, stream := range []struct {
		file **os.File
		kind remotejob.Kind
	}{{&os.Stdout, remotejob.KindStdout}, {&os.Stderr, remotejob.KindStderr}} {
		reader, writer, err := os.Pipe()
		if err != nil {
			return nil, err
		}
		*stream.file = writer
		o.writers = append(o.writers, writer)
		o.relays.Go(func() { o.relay(reader, stream.kind) })
	}
	return o, nil
}

// setPaths は、出力に出る作業コピーの場所を、手元のファイルとして開ける場所に置き換えるようにする。
func (o *output) setPaths(from, to string) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	o.from, o.to = []byte(from+"/"), []byte(to+"/")
}
func (o *output) setLog(log *os.File) {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	o.log = log
}

// touch は、出力をファイルに書かせる回で、ファイルが伸びたことを伝える。
func (o *output) touch() {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	o.last = time.Now()
}
func (o *output) silence() time.Duration {
	o.mutex.Lock()
	defer o.mutex.Unlock()
	return time.Since(o.last)
}
func (o *output) send(kind remotejob.Kind, data []byte) {
	o.mutex.Lock()
	if len(o.from) > 0 {
		data = bytes.ReplaceAll(data, o.from, o.to)
	}
	if o.log != nil {
		_, _ = o.log.Write(data)
	}
	o.mutex.Unlock()
	_, _ = o.conn.Writer(kind).Write(data)
}
func (o *output) relay(reader *os.File, kind remotejob.Kind) {
	chunks := make(chan []byte)
	go func() {
		defer close(chunks)
		for {
			buffer := make([]byte, 64<<10)
			n, err := reader.Read(buffer)
			if n > 0 {
				chunks <- buffer[:n]
			}
			if err != nil {
				return
			}
		}
	}()
	var pending []byte
	for {
		// 改行のない途中経過も、書かれたらすぐに見えるようにする。
		var idle <-chan time.Time
		if len(pending) > 0 {
			idle = time.After(200 * time.Millisecond)
		}
		select {
		case data, ok := <-chunks:
			if !ok {
				if len(pending) > 0 {
					o.send(kind, pending)
				}
				return
			}
			o.touch()
			pending = append(pending, data...)
			if end := bytes.LastIndexByte(pending, '\n') + 1; end > 0 {
				o.send(kind, pending[:end])
				pending = bytes.Clone(pending[end:])
			}
		case <-idle:
			o.send(kind, pending)
			pending = nil
		}
	}
}

// close は、書き終えた出力を送り切る。コマンドが残したプロセスが出力を開いたままにしていることがあるので、いつまでも待たない。
func (o *output) close() {
	if null, err := os.OpenFile(os.DevNull, os.O_WRONLY, 0); err == nil {
		os.Stdout, os.Stderr = null, null
	}
	for _, writer := range o.writers {
		writer.Close()
	}
	sent := make(chan struct{})
	go func() {
		o.relays.Wait()
		close(sent)
	}()
	select {
	case <-sent:
	case <-time.After(3 * time.Second):
	}
}
