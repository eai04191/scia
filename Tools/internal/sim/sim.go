package sim

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"os/signal"
	"scia.tools/internal/tool"
	"slices"
	"strconv"
	"strings"
	"sync/atomic"
	"syscall"
	"time"
)

type DragPoint struct {
	X  float64 `json:"x"`
	Y  float64 `json:"y"`
	DT int     `json:"dt_ms"`
}

func Drag(x1, y1, x2, y2 float64) []DragPoint {
	steps := max(1, int(math.Ceil(math.Hypot(x2-x1, y2-y1)/20)))
	points := []DragPoint{{x1, y1, 0}}
	for i := 1; i <= steps; i++ {
		points = append(points, DragPoint{math.RoundToEven((x1+(x2-x1)*float64(i)/float64(steps))*10) / 10, math.RoundToEven((y1+(y2-y1)*float64(i)/float64(steps))*10) / 10, 32})
	}
	for i := 0; i < 16; i++ {
		y := y2
		if i%2 == 0 {
			y += 0.5
		}
		points = append(points, DragPoint{x2, y, 16})
	}
	return points
}
func Run(args []string) (err error) {
	leaseSeconds, err := envSeconds("LEASE_SECONDS", 1800)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, syscall.SIGHUP, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(signals)
	var exit atomic.Int32
	go func() {
		select {
		case s := <-signals:
			exit.Store(int32(128 + int(s.(syscall.Signal))))
			cancel()
		case <-ctx.Done():
		}
	}()
	defer func() {
		if code := exit.Load(); code != 0 {
			err = tool.ExitCode(code)
		}
	}()
	r := runner{ctx, time.Now, leaseSeconds}
	if len(args) == 0 {
		return fail("使い方: Tools/run sim shot|dump|reset|busy|ready|destination '<端末>' [オプション]、Tools/run sim open '<端末>' <URL>、Tools/run sim ctl '<端末>' <simctlの操作> [引数...]、Tools/run sim axe '<端末>' <操作> [引数...]、Tools/run sim acquire [--wait <秒>] ['<端末>']、Tools/run sim release [--numbered]、Tools/run sim status、Tools/run sim leased ['<端末>']、Tools/run sim drag <x1> <y1> <x2> <y2>")
	}
	operation := args[0]
	args = args[1:]
	switch operation {
	case "shot":
		return r.shot(args)
	case "dump", "reset", "busy", "ready", "destination":
		if len(args) != 1 {
			return fail("使い方: Tools/run sim %s '<端末>'", operation)
		}
		switch operation {
		case "dump":
			return r.dump(args[0])
		case "reset":
			return r.reset(args[0])
		case "busy":
			found, err := busyProcs(args[0], "")
			if err != nil {
				return err
			}
			if found != "" {
				fmt.Printf("使っている処理がある: %s\n%s\n", args[0], found)
			} else {
				fmt.Println("使っている処理はない: " + args[0])
			}
			return nil
		case "ready":
			me, err := borrower()
			if err != nil {
				return err
			}
			if err = r.withGuard(func() error { return r.ready(me, args[0]) }); err != nil {
				return err
			}
			fmt.Println("入れ終えた: " + args[0])
			return nil
		case "destination":
			destination, err := Destination(args[0])
			if err != nil {
				return err
			}
			fmt.Println(destination)
			return nil
		}
	case "open":
		if len(args) != 2 {
			return fail("使い方: Tools/run sim open '<端末>' <URL>")
		}
		return r.open(args[0], args[1])
	case "drag":
		if len(args) != 4 {
			return fail("使い方: Tools/run sim drag <x1> <y1> <x2> <y2>")
		}
		var v [4]float64
		for i, a := range args {
			v[i], err = strconv.ParseFloat(a, 64)
			if err != nil {
				return err
			}
			if math.IsNaN(v[i]) || math.IsInf(v[i], 0) {
				return fail("座標は有限の数にする")
			}
		}
		return json.NewEncoder(os.Stdout).Encode(Drag(v[0], v[1], v[2], v[3]))
	case "acquire":
		return r.acquire(args)
	case "release":
		if len(args) > 1 || (len(args) == 1 && args[0] != "--numbered") {
			return fail("使い方: Tools/run sim release [--numbered]")
		}
		me, err := borrower()
		if err != nil {
			return err
		}
		if err = r.withGuard(func() error { return r.release(me, len(args) > 0) }); err != nil {
			return err
		}
		fmt.Println("返した: " + me)
		return nil
	case "leased":
		sim := ""
		if len(args) > 0 {
			sim = args[0]
		}
		leased, err := r.leased(sim)
		if err != nil {
			return err
		}
		fmt.Println(leased)
		return nil
	case "status":
		return r.status(os.Stdout)
	case "ctl":
		if len(args) < 2 {
			return fail("使い方: Tools/run sim ctl '<端末>' <simctlの操作> [引数...]")
		}
		sims, err := pool(false)
		if err != nil {
			return fail("端末のリストを読めない")
		}
		for _, a := range append([]string{args[0]}, args[2:]...) {
			if a == "booted" || a == "all" {
				return fail("%sは、ほかのスレッドが使っている端末にも届く。借りた端末の名前を書く", a)
			}
			if uuidRE.MatchString(a) {
				return fail("端末は、UDIDではなく名前で書く")
			}
			if slices.Contains(sims, a) {
				if err = r.requireLease(a); err != nil {
					return err
				}
			}
		}
		return tool.Exec("xcrun", append([]string{"simctl", args[1], args[0]}, args[2:]...)...)
	case "axe":
		if len(args) < 2 {
			return fail("使い方: Tools/run sim axe '<端末>' <操作> [引数...]")
		}
		sims, err := pool(false)
		if err != nil {
			return fail("端末のリストを読めない")
		}
		if !slices.Contains(sims, args[0]) {
			return fail("貸す端末の名前で書く: %s", args[0])
		}
		if err = r.requireLease(args[0]); err != nil {
			return err
		}
		if !slices.Contains([]string{"tap", "swipe", "drag", "draw", "touch", "type", "key", "key-sequence", "key-combo", "button", "gesture", "slider", "hinge", "rotate", "describe-ui", "displays"}, args[1]) {
			return fail("対応していないAXeの操作: %s", args[1])
		}
		for _, a := range args[2:] {
			if a == "--" {
				break
			}
			if a == "--udid" || strings.HasPrefix(a, "--udid=") {
				return fail("--udidは渡さない。借りた端末の名前から決める")
			}
		}
		d, err := findDevice(args[0])
		if err != nil {
			return err
		}
		return tool.Exec("axe", append([]string{args[1], "--udid", d.UDID}, args[2:]...)...)
	case "__acquire_try":
		if len(args) < 1 || len(args) > 2 {
			return fail("借り手が必要")
		}
		want := ""
		if len(args) == 2 {
			want = args[1]
		}
		out, err := r.acquireTry(args[0], want)
		if err != nil {
			return err
		}
		fmt.Println(out)
		return nil
	case "__release":
		if len(args) < 1 || len(args) > 2 {
			return fail("借り手が必要")
		}
		return r.release(args[0], len(args) > 1 && args[1] == "numbered")
	case "__release_one":
		if len(args) != 2 {
			return fail("借り手と端末が必要")
		}
		return r.releaseOne(args[0], args[1])
	case "__ready":
		if len(args) != 2 {
			return fail("端末と借り手が必要")
		}
		return r.ready(args[1], args[0])
	}
	return fail("知らない操作: %s", operation)
}
