/// 返信先から自動で入れた文字（本文の宛先と、注意書き）のうち、欄の文に残っている範囲（UTF-16）。
/// 一部だけを消したり、間に書いたりできるので、残った文字を見ただけでは、自分で書いたものかどうかが分からない。
struct PrefilledText {
    private var ranges: [Range<Int>] = []
    /// 変わる前の文と、そのときの範囲。変わった順に並べる。取り消しで前の文に戻ったら、範囲も戻す。
    /// 1回の取り消しで、続けて消した文字がまとめて戻る。自分の文から続けて自動で入れた文字まで消すこともあるので、自動で入れた文字が減ったときに限らず、変わるたびに残す。
    /// 同じ文でも、自動で入れた文字がどこに残っているかが違うことがあるので、文ごとに1つにまとめない。
    /// 1回の取り消しで、消して打ち直して消した分がまとめて戻ることもある。途中に戻った先と同じ文があっても取り違えないよう、1回分の始まりかも残す。
    /// 残す数に上限を設けない。上限より前の文に取り消しで戻ると、自動で入れた文字が自分で書いたものに数えられる。1回の変更で増えるのは100バイトほどで、下書きを空に戻すか入れ替えると全部消える。
    private var undoable: [Snapshot] = []
    /// 取り消す前の文と、そのときの範囲。取り消した順に並べる。やり直しで同じ文に戻ったら、範囲も戻す。
    private var redoable: [Snapshot] = []

    init() {}

    /// 空の欄に`text`を自動で入れた。
    init(_ text: String) {
        replacePrefix(ofLength: 0, withLength: text.utf16.count)
    }

    /// 先頭から`length`までを、自動で長さ`newLength`の文字に替えた。
    mutating func replacePrefix(ofLength length: Int, withLength newLength: Int) {
        replace(0 ..< length, withLength: newLength)
        if newLength > 0 { ranges.append(0 ..< newLength) }
    }

    /// 使う人が、文を`old`から`new`に変えた。変わったところに入った文字は、自分で書いたもの。
    /// - Parameter caret: 変わったあとのカーソルの位置。同じ文字が続くところでは、文を比べただけでは、どの文字が消えたのかを決められない。
    /// - Parameter step: 取り消しかやり直しで変わったなら、そのどちらか。自動で入れた文字が戻るのは、このときだけ。
    /// - Parameter startsUndo: この変更から、取り消しの新しい1回分が始まる。falseなら、前の変更と一緒に1回の取り消しで戻る。
    mutating func textDidChange(from old: String, to new: String, caret: Int?, by step: ComposeUndoStep?, startsUndo: Bool) {
        // 自動で入れた文字が一度もなければ、戻るものもない。
        guard !(ranges.isEmpty && undoable.isEmpty && redoable.isEmpty) else { return }
        // 濁点を分けた文字とまとめた文字は、`String`のまま比べると等しいが、範囲がずれる。
        let old = Array(old.utf16)
        let new = Array(new.utf16)
        // 文が同じでも、取り消しの1回分になっていれば残す。消して同じ文字を打ち直した分を1回で取り消すと、文は同じまま、打ち直した文字が元の文字に戻る。
        guard old != new || startsUndo || step != nil else { return }
        let before = Snapshot(text: TextKey(old), ranges: ranges, startsUndo: startsUndo || step != nil)
        var restored: Snapshot?
        switch step {
        case .undo:
            restored = Self.move(to: TextKey(new), from: &undoable, leaving: before, in: &redoable)
        case .redo:
            restored = Self.move(to: TextKey(new), from: &redoable, leaving: before, in: &undoable)
        case nil:
            undoable.append(before)
            redoable = []
        }
        if let restored {
            ranges = restored.ranges
        } else {
            replaceDifference(from: old, to: new, caret: caret)
        }
    }

    /// 取り消しかやり直しで`text`に戻ったら、そこまでの変更を`source`から取り出し、逆の順で`destination`の後ろに足す。
    /// 同じ文が何度も出てくるので、1回分の始まりを先に、新しいほうから探す。
    /// - Returns: `text`に戻ったところ。残していない文ならnil。
    private static func move(to text: TextKey, from source: inout [Snapshot], leaving current: Snapshot, in destination: inout [Snapshot]) -> Snapshot? {
        destination.append(current)
        guard let index = source.lastIndex(where: { $0.startsUndo && $0.text == text }) ?? source.lastIndex(where: { $0.text == text }) else { return nil }
        let restored = source[index]
        // 逆にたどるときの1回分の始まりは、間を飛ばした先の`current`だけ。
        destination += source[(index + 1)...].reversed().map { Snapshot(text: $0.text, ranges: $0.ranges, startsUndo: false) }
        source.removeSubrange(index...)
        return restored
    }

    private mutating func replaceDifference(from old: [UInt16], to new: [UInt16], caret: Int?) {
        let sameTail = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
        let tail = min(sameTail, caret.map { max(new.count - $0, 0) } ?? sameTail)
        let head = min(zip(old, new).prefix { $0 == $1 }.count, min(old.count, new.count) - tail)
        replace(head ..< old.count - tail, withLength: new.count - tail - head)
    }

    /// `text`から、自動で入れて残っている文字を除く。
    func removed(from text: String) -> String {
        let written = text.utf16.enumerated().filter { index, _ in !ranges.contains { $0.contains(index) } }
        return String(decoding: written.map(\.element), as: UTF16.self)
    }

    private mutating func replace(_ range: Range<Int>, withLength length: Int) {
        let shift = length - range.count
        ranges = ranges.flatMap { old -> [Range<Int>] in
            let tail = old.clamped(to: range.upperBound ..< max(old.upperBound, range.upperBound))
            return [old.clamped(to: 0 ..< range.lowerBound), tail.lowerBound + shift ..< tail.upperBound + shift]
        }.filter { !$0.isEmpty }
    }

    private struct Snapshot {
        let text: TextKey
        let ranges: [Range<Int>]
        /// 1回の取り消し（`redoable`では、やり直し）で戻るところ。
        let startsUndo: Bool
    }

    /// 文を見分けるキー。変わるたびに残すので、長い文でもメモリを使いすぎないよう、文そのものではなくハッシュを持つ。
    /// ハッシュが別の文と同じになると範囲を取り違えるが、64ビットなので、1つの下書きで1万回変えても、同じになる見込みは1000億分の1に満たない。
    /// 取り違えても範囲が文の外に出ないよう、長さも同じものだけを同じ文とみなす。
    private struct TextKey: Equatable {
        private let length: Int
        private let hash: Int

        init(_ text: [UInt16]) {
            length = text.count
            hash = text.hashValue
        }
    }
}
