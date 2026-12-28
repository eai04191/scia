package remoteworker

import (
	"encoding/json"
	"fmt"
	"os"
	"scia.tools/internal/remotejob"
	"scia.tools/internal/tool"
	"slices"
	"time"
)

// 短いもの専用の枠の数
const quickSlots = 2

// 準備に失敗した枠は、この間、ほかの枠より後に回す。すぐに失敗して空く枠に、依頼が集まらないようにする。
const faultPeriod = 10 * time.Minute

type slot struct {
	name string
	kind string
	// 枠に付いた端末。短いもの専用の枠では空
	sim    string
	number int
	lock   *os.File
}

// slotState は、次にどの枠を選ぶかを決めるための記録。
type slotState struct {
	Source string    `json:"source"`
	Used   time.Time `json:"used"`
	Fault  time.Time `json:"fault"`
	Tidied time.Time `json:"tidied"`
}

func allSlots(sims []string) []slot {
	var slots []slot
	for i := range quickSlots {
		slots = append(slots, slot{name: fmt.Sprintf("quick-%d", i+1), kind: remotejob.SlotQuick, number: i + 1})
	}
	for i, sim := range sims {
		slots = append(slots, slot{name: fmt.Sprintf("slot-%d", i+1), kind: remotejob.SlotDevice, sim: sim, number: i + 1})
	}
	return slots
}
func (w *worker) stateFile(s slot) string { return w.base(s.name + ".json") }
func (w *worker) slotState(s slot) slotState {
	var state slotState
	if data, err := os.ReadFile(w.stateFile(s)); err == nil {
		_ = json.Unmarshal(data, &state)
	}
	return state
}
func (w *worker) saveSlotState(s slot, state slotState) error {
	data, err := json.Marshal(state)
	if err != nil {
		return err
	}
	return os.WriteFile(w.stateFile(s), data, 0644)
}

// lastRun は、同じ場所からの依頼をこの枠で最後に走らせた時刻を返す。そのときのビルドが残っていなければfalseを返す。
func (w *worker) lastRun(s slot, state slotState) (time.Time, bool) {
	if w.request.Foreign {
		info, err := os.Stat(w.project(s.name))
		if err != nil {
			return time.Time{}, false
		}
		return info.ModTime(), true
	}
	return state.Used, state.Source == w.request.Source
}

// candidates は、今使ってよい枠を、試す順に返す。短いもの専用の枠、最近失敗していない枠、差分ビルドに使えるものが残っている枠の順に優先し、残っていれば今の中身に近い新しいものから、なければ長く使っていない枠から選ぶ。
func (w *worker) candidates() []slot {
	allowed := w.allowedSlots()
	var slots []slot
	states := map[string]slotState{}
	for _, s := range allSlots(w.request.Sims) {
		if !slices.Contains(allowed, s.kind) || w.faulty[s.name] {
			continue
		}
		slots = append(slots, s)
		states[s.name] = w.slotState(s)
	}
	rank := func(s slot) []int64 {
		state := states[s.name]
		flag := func(value bool) int64 {
			if value {
				return 1
			}
			return 0
		}
		last, warm := w.lastRun(s, state)
		order := state.Used.UnixMilli()
		if warm {
			order = -last.UnixMilli()
		}
		return []int64{flag(s.kind != remotejob.SlotQuick), flag(time.Since(state.Fault) < faultPeriod), flag(!warm), order}
	}
	slices.SortStableFunc(slots, func(a, b slot) int { return slices.Compare(rank(a), rank(b)) })
	return slots
}

// takeSlot は、枠が空くのを待って取る。待っている間に手元から届く指示で、使ってよい枠が変わる。
func (w *worker) takeSlot() (*slot, error) {
	checked := time.Time{}
	for {
		if time.Since(checked) >= 3*time.Second {
			if err := refused(); err != nil {
				return nil, err
			}
			checked = time.Now()
		}
		candidates := w.candidates()
		for _, s := range candidates {
			lock, err := tool.Lock(w.ctx, w.base(s.name+".lock"), 0)
			if tool.Code(err) == remotejob.ExitBusy {
				continue
			}
			if err != nil {
				return nil, err
			}
			s.lock = lock
			state := w.slotState(s)
			state.Source, state.Used = w.request.Source, time.Now()
			return &s, w.saveSlotState(s, state)
		}
		if w.request.NoWait {
			return nil, tool.ExitCode(remotejob.ExitBusy)
		}
		if len(w.faulty) > 0 && len(candidates) == 0 {
			return nil, errNoUsableSlot
		}
		timer := time.NewTimer(100 * time.Millisecond)
		select {
		case <-w.ctx.Done():
			timer.Stop()
			return nil, w.cause()
		case <-timer.C:
		}
	}
}
