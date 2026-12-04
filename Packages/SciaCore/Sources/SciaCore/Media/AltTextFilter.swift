import Foundation

/// 添付ファイルの代替テキストのうち、説明として読む意味のあるものを選ぶ。
public enum AltTextFilter {
    /// 説明として意味のある代替テキスト。なければnil。
    /// 空白のみの文字列は設定にかかわらず常に除外する。`ignoresUseless`がtrueなら、投稿クライアントが自動で付与する定型文字列も除外する。
    /// 前後の空白を除いて完全一致するものだけを対象にし、説明の一部に含むもの（「Screenshot of ...」など）は残す。
    /// 返す文字列は受け取ったまま加工しない。
    public static func meaningful(_ description: String?, ignoresUseless: Bool) -> String? {
        guard let description else { return nil }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if ignoresUseless && isUseless(trimmed) { return nil }
        return description
    }

    /// 投稿クライアントが自動で付与する、説明として意味のない文字列。
    /// undefinedは、JavaScriptで未設定の値を文字列にしたものなので、大文字・小文字を区別する。
    /// Screenshotと、貼り付けた画像に付くファイル名のimage.pngは、書き方の揺れがあっても説明にならないため、区別しない。
    private static func isUseless(_ trimmed: String) -> Bool {
        trimmed == "undefined"
            || trimmed.caseInsensitiveCompare("Screenshot") == .orderedSame
            || trimmed.caseInsensitiveCompare("image.png") == .orderedSame
    }
}

extension MediaAttachment {
    /// 説明として意味のない代替テキストを除いた添付ファイル。
    public func filteringAltText(ignoresUseless: Bool) -> MediaAttachment {
        let filtered = AltTextFilter.meaningful(description, ignoresUseless: ignoresUseless)
        guard filtered != description else { return self }
        return replacingDescription(filtered)
    }
}
