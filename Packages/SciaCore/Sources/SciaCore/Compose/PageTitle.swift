public import Foundation

/// リンク先ページのHTMLから、本文に挿入するタイトルを抽出する。
/// og:titleを優先し、なければ最初の`<title>`を使う。YouTubeの`<title>`は「- YouTube」が付き、ページの先頭には中身のない`<title>YouTube</title>`もあるため。
///
/// HTMLのパースや全体への正規表現マッチは行わず、バイト列から`og:title`と`<title`の位置を探し、その周辺の一定範囲だけを文字列にデコードして読む。
/// 受信が進むたびに再確認するため、全体を先頭から調べ直したり、閉じられていないタグのたびに末尾まで探したりすると、
/// `og:title`や`<title`を大量に並べたページで計算量が二乗に増えて端末がフリーズするため。
/// 探索範囲に収まらない長いタグや、上限回数を超えた先のog:titleは検出できないが、そのようなページは実際には見かけない。
public enum PageTitle {
    /// 探索する`og:title`の出現回数の上限。script内などに同じ文字列があっても、本物のmetaはこの回数以内に現れる。
    static let maxOGTitleCandidates = 32
    /// 探索する`<title`の出現回数の上限。
    static let maxTitleCandidates = 8
    /// `og:title`から前方にさかのぼって`<meta`を探す範囲（バイト数）。
    static let metaLookBehind = 512
    /// タグの末尾や`</title>`を探す範囲（バイト数）。
    static let tagWindow = 4096

    public static func title(in data: Data, contentType: String?) -> String? {
        var scanned = 0
        return title(in: data, contentType: contentType, scanned: &scanned)
    }

    /// - Parameter scanned: 探索で走査したバイト数を加算する。テストで計算量がページサイズに対して線形に収まることを、実行時間に依存せず検証するために使う。
    static func title(in data: Data, contentType: String?, scanned: inout Int) -> String? {
        let encoding = encoding(of: data, contentType: contentType)
        return ogTitle(in: data, encoding: encoding, scanned: &scanned) ?? titleElement(in: data, encoding: encoding, scanned: &scanned)
    }

    /// 空でないog:titleのmetaタグを閉じの`>`まで読み終えたか。読み終えていれば、残りの受信を打ち切ってよい。
    /// scriptの中の`og:title`という文字列や、空のog:titleでは止めない。本物のog:titleがあとに出てくることがあるため。
    /// - Parameter offset: ここより前は前回までに探索済み。探索済みの分をもう一度調べないよう、ここから探す。
    ///   前回の末尾で途切れていたタグも検出できるよう、呼び出し側は探索範囲の分だけ手前にずらして渡す。
    public static func hasOGTitle(in data: Data, contentType: String?, searchingFrom offset: Int = 0) -> Bool {
        var scanned = 0
        return hasOGTitle(in: data, contentType: contentType, searchingFrom: offset, scanned: &scanned)
    }

    /// - Parameter scanned: 探索で走査したバイト数を加算する。
    static func hasOGTitle(in data: Data, contentType: String?, searchingFrom offset: Int = 0, scanned: inout Int) -> Bool {
        ogTitle(in: data, encoding: encoding(of: data, contentType: contentType), from: offset, scanned: &scanned) != nil
    }

    private static func ogTitle(in data: Data, encoding: String.Encoding, from offset: Int = 0, scanned: inout Int) -> String? {
        let tags: [Range<Int>] = data.withUnsafeBytes { bytes in
            var tags: [Range<Int>] = []
            var from = max(0, offset)
            for _ in 0..<maxOGTitleCandidates {
                guard let found = find("og:title", in: bytes, from: from, to: bytes.count, scanned: &scanned) else { break }
                from = found + 1
                guard let start = findLast("<meta", in: bytes, from: max(0, found - metaLookBehind), to: found, scanned: &scanned),
                      let end = tagEnd(in: bytes, from: start, scanned: &scanned)
                else { continue }
                tags.append(start..<end)
            }
            return tags
        }
        for tag in tags {
            let attributes = attributes(in: text(of: data, range: tag, encoding: encoding))
            let key = (attributes["property"] ?? attributes["name"])?.lowercased()
            if key == "og:title", let content = attributes["content"].map(HTMLEntities.decode), !content.isEmpty {
                return content
            }
        }
        return nil
    }

    /// 閉じタグ`</title>`までが探索範囲に収まる最初の`<title>`の内容。`<title>`の内部はテキストのみなので、`<`を含んでも閉じタグまでを内容とする。
    private static func titleElement(in data: Data, encoding: String.Encoding, scanned: inout Int) -> String? {
        let inner: Range<Int>? = data.withUnsafeBytes { bytes in
            var from = 0
            for _ in 0..<maxTitleCandidates {
                guard let found = find("<title", in: bytes, from: from, to: bytes.count, scanned: &scanned) else { return nil }
                from = found + 1
                // `<titlex`のような別名のタグを除外する。
                let next = found + 6
                guard next < bytes.count, bytes[next] == UInt8(ascii: ">") || isSpace(bytes[next]),
                      let open = tagEnd(in: bytes, from: found, scanned: &scanned),
                      let close = find("</title", in: bytes, from: open, to: min(bytes.count, open + tagWindow), scanned: &scanned)
                else { continue }
                return open..<close
            }
            return nil
        }
        guard let inner else { return nil }
        let title = HTMLEntities.decode(text(of: data, range: inner, encoding: encoding))
        return title.isEmpty ? nil : title
    }

    /// `start`の`<`から始まるタグの閉じ`>`の次の位置。属性値内の`>`でタグを区切らないよう、引用符内は読み飛ばす。探索範囲に収まらなければnil。
    private static func tagEnd(in bytes: UnsafeRawBufferPointer, from start: Int, scanned: inout Int) -> Int? {
        var quote: UInt8?
        let end = min(bytes.count, start + tagWindow)
        for index in start..<end {
            let byte = bytes[index]
            if let open = quote {
                if byte == open { quote = nil }
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                quote = byte
            } else if byte == UInt8(ascii: ">") {
                scanned += index + 1 - start
                return index + 1
            }
        }
        scanned += end - start
        return nil
    }

    /// `from`から`to`の範囲で`needle`を探す。1バイトずつ比較すると遅いため、`Data.range(of:)`で検索する。
    /// 大文字と小文字の違いは、すべての組み合わせではなく、HTMLでよく見る書き方（小文字、大文字、先頭の英字だけ大文字）だけを探す。
    private static func find(_ needle: String, in bytes: UnsafeRawBufferPointer, from: Int, to: Int, scanned: inout Int) -> Int? {
        guard to - from >= needle.utf8.count, let base = bytes.baseAddress else { return nil }
        let haystack = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + from), count: to - from, deallocator: .none)
        let found = spellings(of: needle).map { haystack.range(of: $0) }
        // 見つからなかった表記は末尾まで走査している。
        scanned += found.reduce(0) { $0 + ($1?.upperBound ?? haystack.count) }
        return found.compactMap { $0?.lowerBound }.min().map { $0 + from }
    }

    private static func spellings(of needle: String) -> [Data] {
        let lower = needle.lowercased()
        var capitalized = Array(lower.utf8)
        if let first = capitalized.firstIndex(where: { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0) }) {
            capitalized[first] -= 32
        }
        return [Data(lower.utf8), Data(needle.uppercased().utf8), Data(capitalized)]
    }

    private static func findLast(_ needle: String, in bytes: UnsafeRawBufferPointer, from: Int, to: Int, scanned: inout Int) -> Int? {
        let needle = Array(needle.utf8)
        guard to - from >= needle.count else { return nil }
        let found = (from...(to - needle.count)).reversed().first { matches(needle, in: bytes, at: $0) }
        scanned += to - (found ?? from)
        return found
    }

    private static func matches(_ needle: [UInt8], in bytes: UnsafeRawBufferPointer, at index: Int) -> Bool {
        needle.indices.allSatisfy { lowercased(bytes[index + $0]) == needle[$0] }
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || (0x09...0x0D).contains(byte)
    }

    private static let attributePattern = regex(#"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#)
    private static let metaCharsetPattern = regex(#"<meta\b[^>]*charset\s*=\s*["']?([-A-Za-z0-9_:.]+)"#)
    private static let headerCharsetPattern = regex(#"charset\s*=\s*["']?([-A-Za-z0-9_:.]+)"#)

    /// 属性名を小文字に正規化して辞書にする。
    private static func attributes(in tag: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in attributePattern.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let name = Range(match.range(at: 1), in: tag) else { continue }
            let value = (2...4).lazy.compactMap { Range(match.range(at: $0), in: tag) }.first.map { String(tag[$0]) } ?? ""
            result[tag[name].lowercased()] = value
        }
        return result
    }

    /// 文字コードは、ヘッダーのcharset、ページの先頭のmetaのcharset、UTF-8の順に決める。
    private static func encoding(of data: Data, contentType: String?) -> String.Encoding {
        contentType.flatMap { charset(in: $0, pattern: headerCharsetPattern) }
            ?? charset(in: String(decoding: data.prefix(2048), as: UTF8.self), pattern: metaCharsetPattern)
            ?? .utf8
    }

    /// 切り出した範囲を文字列にデコードする。範囲は`<`や`>`などのASCII文字で区切るため、Shift_JISなどでも文字の途中で切れない。
    /// 読み込み上限によってマルチバイト文字の途中で切れた`<title>`に対応するため、デコードに失敗した場合は末尾を数バイトずつ削って再試行する。
    private static func text(of data: Data, range: Range<Int>, encoding: String.Encoding) -> String {
        let slice = data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)]
        for dropped in 0...3 {
            if let text = String(data: slice.dropLast(dropped), encoding: encoding) {
                return text
            }
        }
        return String(decoding: slice, as: UTF8.self)
    }

    private static func charset(in text: String, pattern: NSRegularExpression) -> String.Encoding? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let name = Range(match.range(at: 1), in: text)
        else { return nil }
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(text[name] as CFString)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    // パターンは固定文字列であり、コンパイルに失敗するのは記述ミスのみなので、起動時にクラッシュさせる。
    private static func regex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        } catch {
            preconditionFailure("正規表現が不正です: \(pattern)")
        }
    }
}

/// リンク先のページを取得し、`PageTitle`でタイトルを抽出する。
/// YouTubeはog:titleがHTMLの500KBを過ぎたあたりにあるため、og:titleのmetaを読み終えるまで、上限まで読み進める。
/// 通信は`HTTPClient`経由で行い、ほかの経路と同じルール（レート制限の再開時刻までホスト単位で待機するなど）に従う。2xx以外は`HTTPStatusError`で失敗させる。
public struct PageTitleLoader: Sendable {
    /// 読み込むバイト数の上限。
    public static let maxByteCount = ResponseLimit.pageTitle
    private static let checkInterval = 16_384

    private let client: HTTPClient

    public init(client: HTTPClient) {
        self.client = client
    }

    /// HTMLでないページ（画像やPDFなど）と、タイトルのないページはnil。
    public func title(of url: URL) async throws -> String? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.1", forHTTPHeaderField: "Accept")
        // 上限超過でストリームがエラーになる前に、上限に達した時点で読み込みを打ち切る。
        let (body, response) = try await client.open(request, limit: Self.maxByteCount, scope: .host)
        let contentType = response.value(forHTTPHeaderField: "Content-Type")
        guard Self.isHTML(contentType) else { return nil }
        var data = Data()
        var checked = 0
        for try await chunk in body {
            data.append(chunk)
            if data.count >= Self.maxByteCount { break }
            if data.count - checked >= Self.checkInterval {
                let searchFrom = checked - PageTitle.metaLookBehind - PageTitle.tagWindow
                checked = data.count
                if PageTitle.hasOGTitle(in: data, contentType: contentType, searchingFrom: searchFrom) { break }
            }
        }
        // キャンセルされた場合、ストリームはエラーにならず終了するため、途中のデータからタイトルを抽出しないよう確認する。
        try Task.checkCancellation()
        return PageTitle.title(in: data.prefix(Self.maxByteCount), contentType: contentType)
    }

    /// Content-Typeヘッダーがない場合はHTMLとみなす。
    static func isHTML(_ contentType: String?) -> Bool {
        guard let mime = contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased(), !mime.isEmpty else { return true }
        return mime == "text/html" || mime == "application/xhtml+xml"
    }
}
