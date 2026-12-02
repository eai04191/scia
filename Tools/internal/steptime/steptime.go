package steptime

import (
	"fmt"
	"os"
	"scia.tools/internal/tool"
	"strconv"
	"time"
)

func Append(path, line string) error {
	if path == "" {
		return nil
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0666)
	if err != nil {
		return err
	}
	_, err = f.WriteString(line)
	closeErr := f.Close()
	if err != nil {
		return err
	}
	return closeErr
}
func Record(name string, start int64, code int, end int64) error {
	result := strconv.Itoa(code)
	if code == 0 {
		result = "ok"
	}
	return Append(os.Getenv("SCIA_STEP_LOG"), fmt.Sprintf("%d\t%s\t%d\t%s\n", start, name, end-start, result))
}
func Run(args []string) error {
	if len(args) > 0 {
		switch args[0] {
		case "run":
			if len(args) >= 3 {
				start := time.Now().Unix()
				err := tool.Run(args[2], args[3:]...)
				recordErr := Record(args[1], start, tool.Code(err), time.Now().Unix())
				if err != nil {
					return tool.ExitCode(tool.Code(err))
				}
				return recordErr
			}
		case "record":
			if len(args) == 4 || len(args) == 5 {
				if os.Getenv("SCIA_STEP_LOG") == "" {
					return nil
				}
				start, err := strconv.ParseInt(args[2], 10, 64)
				if err != nil {
					return err
				}
				code, err := strconv.Atoi(args[3])
				if err != nil {
					return err
				}
				end := time.Now().Unix()
				if len(args) == 5 {
					end, err = strconv.ParseInt(args[4], 10, 64)
					if err != nil {
						return err
					}
				}
				return Record(args[1], start, code, end)
			}
		case "place":
			if len(args) == 2 {
				return Append(os.Getenv("SCIA_STEP_LOG"), "place\t"+args[1]+"\n")
			}
		}
	}
	return fmt.Errorf("使い方: Tools/run step-time run <段階> <コマンド>... | record <段階> <始めたUNIX時刻> <終了コード> | place <場所>")
}
