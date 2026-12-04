import SciaCore
import UIKit

/// ビューアの1ページで描く中身。投稿の添付ファイルか、投稿欄で選んだローカルメディア。
///
/// ローカルメディアを、ローカルファイルのURLで作ったダミーの`MediaAttachment`にしない。IDがサーバーのものと混ざり、
/// `MediaImageStore<UIImage>`がローカルファイルをキャッシュにコピーしてしまい、共有や保存の対象が一時ファイルになってしまうため。
struct MediaViewerItem {
    /// 開閉の起点のサムネイルを探すキー。投稿の添付ファイルはそのID、ローカルメディアは下書きの添付のID。
    let id: String
    let kind: MediaAttachment.Kind
    /// 幅を高さで割った値。分からなければnil。
    let aspectRatio: Double?
    /// 代替テキスト。空ならnil。書き終えた値を、投稿欄から届く前にビューア上で先に見せるため、変更可能にしている。
    var description: String?
    let source: Source
    /// ローカルメディアの、アップロードと代替テキストの送信の状態。投稿の添付ファイルではnil。
    let draftStatus: ComposeAttachmentStatus?
    /// ローカルメディアのアップロード進捗。0から1。アップロード中でなければnil。
    let draftProgress: Double?
    /// ローカルメディアを、サーバーの上限に合わせてリサイズした際の前後の情報。
    let draftReduction: MediaReduction?
    /// 自分のサーバーにない添付ファイルを、記録した読み込み先で開いたときの、記録を適用する前の添付ファイル。読み込めなかったら、これで再問い合わせから開き直す。
    let rememberedUnfetched: MediaAttachment?
    /// 画像の読み込みを打ち切る大きさ。何も聞かずに元のサーバーから開いた、自分のサーバーにない画像に付ける（docs/unfetched-media.mdの「上限」）。
    var readLimit: Int?

    enum Source {
        case server(MediaAttachment)
        /// ローカルファイルと、投稿欄で作ったサムネイル。ファイルは読み込み完了までnil。
        case local(file: LocalMediaFile?, thumbnail: UIImage?)
    }

    init(_ attachment: MediaAttachment, rememberedUnfetched: MediaAttachment? = nil) {
        id = attachment.id
        kind = attachment.type
        aspectRatio = attachment.aspectRatio
        description = attachment.description.flatMap { $0.isEmpty ? nil : $0 }
        source = .server(attachment)
        draftStatus = nil
        draftProgress = nil
        draftReduction = nil
        self.rememberedUnfetched = rememberedUnfetched
    }

    /// 投稿欄で選んだメディア。縦横比はサムネイルから決め、サムネイルを作る前はnilにする。
    init(id: String, kind: MediaAttachment.Kind, description: String, file: LocalMediaFile?, thumbnail: UIImage?, status: ComposeAttachmentStatus, progress: Double? = nil, reduction: MediaReduction? = nil) {
        self.id = id
        self.kind = kind
        aspectRatio = thumbnail.flatMap { $0.size.height > 0 ? Double($0.size.width / $0.size.height) : nil }
        self.description = description.isEmpty ? nil : description
        source = .local(file: file, thumbnail: thumbnail)
        draftStatus = status
        draftProgress = progress
        draftReduction = reduction
        rememberedUnfetched = nil
    }

    /// 投稿欄で編集中の投稿にすでに添付されているファイル。開閉の起点は投稿欄のサムネイルなので、IDは下書きの添付のIDにする。
    /// 代替テキストは、投稿欄で書き換えた値を出す。
    init(id: String, attached attachment: MediaAttachment, description: String, status: ComposeAttachmentStatus) {
        self.id = id
        kind = attachment.type
        aspectRatio = attachment.aspectRatio
        self.description = description.isEmpty ? nil : description
        source = .server(attachment)
        draftStatus = status
        draftProgress = nil
        draftReduction = nil
        rememberedUnfetched = nil
    }

    /// 投稿の添付ファイル。ローカルメディアではnil。
    var serverAttachment: MediaAttachment? {
        guard case .server(let attachment) = source else { return nil }
        return attachment
    }

    /// ローカルファイル。投稿の添付ファイルと、読み込む前のローカルメディアではnil。
    var localFile: LocalMediaFile? {
        guard case .local(let file, _) = source else { return nil }
        return file
    }

    /// 投稿欄で作ったサムネイル。
    var localThumbnail: UIImage? {
        guard case .local(_, let thumbnail) = source else { return nil }
        return thumbnail
    }
}
