public import Foundation

/// 共有や保存のために、添付ファイルの元ファイルを用意する処理。ビューアを閉じても保存を続けられるよう、ビューアの外（セッション）で保持する。
/// 仕様はdocs/notices.mdの「場面ごと」の「ダウンロード」と「複数のダウンロード」にある。
///
/// 保存は並行してダウンロードし、完了順に通知する。共有は1件だけにし、新しく開始したら前の共有分を停止する。
/// 同じファイルを保存と共有の両方で求めたら、1回だけダウンロードして両方に使う。
@MainActor
public final class MediaTransfers {
    public enum Purpose: Sendable, Hashable {
        case save
        case share
    }

    /// 用意するファイルと、チップに使うその対象情報。
    public struct Target: Sendable, Equatable {
        public let url: URL
        /// 失敗時にどの添付ファイルのものか分かる文言にするために持つ。
        public let kind: MediaAttachment.Kind
        /// 添付ファイルの投稿。「操作の状況」の行から投稿を開くために持つ。
        public let subject: OperationStatus.Subject?

        public init(url: URL, kind: MediaAttachment.Kind, subject: OperationStatus.Subject?) {
            self.url = url
            self.kind = kind
            self.subject = subject
        }
    }

    public struct Transfer: Sendable, Identifiable, Equatable {
        public let id: UUID
        public let target: Target
        public internal(set) var purposes: Set<Purpose>
        /// ダウンロード開始からの進捗。0から1。全体サイズが分かるまでは0。ローカルにあってダウンロードしていなければnil。
        public internal(set) var fraction: Double?
        /// ダウンロードを終えて写真に追加中。もう停止できない。
        public internal(set) var isFinishing = false

        /// チップに出すか。ローカルにあったものはすぐ完了するため、ダウンロードを開始したものだけを出す。
        public var isVisible: Bool { fraction != nil }
        /// 停止できるか。写真に追加し始めたら停止できない。
        public var isStoppable: Bool { !isFinishing }
    }

    /// 完了したこと、失敗したこと。受けた側が、開いているビューアかタイムラインに通知する。
    public enum Event {
        /// 写真に保存した。
        case saved(Transfer)
        /// 共有に渡すファイルを用意した。
        case shareReady(Transfer, file: URL)
        /// ダウンロードできなかったか、写真に追加できなかった。`purpose`は失敗した操作で、保存と共有の両方を求めていたら保存にする。
        case failed(Transfer, purpose: Purpose, Failure)
        /// ビューアを閉じたため、共有のためにダウンロード中のものを停止した。
        case shareStopped(Transfer)
    }

    public enum Failure {
        case download(any Error)
        case save(any Error)
    }

    /// `url`のファイルの、共有や保存に渡すコピーを返す。ローカルになければダウンロードし、開始したら0を、その後は進捗を0から1で`onProgress`に渡す。
    /// 呼び出し側のタスクをキャンセルしたら、通信も停止する。
    public typealias Fetch = @MainActor (_ url: URL, _ onProgress: @escaping @MainActor (Double) -> Void) async throws -> URL
    /// ファイルを写真に追加する。
    public typealias SaveToPhotos = @MainActor (URL) async throws -> Void

    /// 開始した順。完了したもの、停止したもの、失敗したものは外す。
    public private(set) var transfers: [Transfer] = []
    /// `transfers`が変わった。
    public var onChange: (@MainActor () -> Void)?
    /// 完了したか失敗した。呼ぶ時点で、そのものは`transfers`から外してある。
    public var onEvent: (@MainActor (Event) -> Void)?

    private let fetch: Fetch
    private let saveToPhotos: SaveToPhotos
    private var tasks: [Transfer.ID: Task<Void, Never>] = [:]
    /// 完了していない処理の数。停止したものも、キャンセルを受けて戻り切るまで数える。停止後に何も起きないことをテストで確認するのに使う。
    public private(set) var runningCount = 0

    public init(fetch: @escaping Fetch, saveToPhotos: @escaping SaveToPhotos) {
        self.fetch = fetch
        self.saveToPhotos = saveToPhotos
    }

    public func transfer(_ id: Transfer.ID) -> Transfer? {
        transfers.first { $0.id == id }
    }

    /// `target`のファイルを用意して、`purpose`の操作をする。
    /// 共有なら、ほかのファイルの共有のためにダウンロード中のものを停止する。同じファイルをダウンロード中なら、再ダウンロードせずに操作を追加する。
    /// - Returns: 操作を担当するTransferのid。
    @discardableResult
    public func start(_ purpose: Purpose, _ target: Target) -> Transfer.ID {
        if purpose == .share {
            dropSharing { $0.target.url != target.url }
        }
        let id: Transfer.ID
        if let index = transfers.firstIndex(where: { $0.target.url == target.url && ($0.purposes.contains(purpose) || !$0.isFinishing) }) {
            transfers[index].purposes.insert(purpose)
            id = transfers[index].id
        } else {
            let transfer = Transfer(id: UUID(), target: target, purposes: [purpose])
            transfers.append(transfer)
            runningCount += 1
            tasks[transfer.id] = Task { [weak self] in
                // 共有と保存は、使う人が選んだ操作なので、レート制限で止められている間も送る（docs/network.md）。
                await RequestPurpose.$current.withValue(.action) {
                    await self?.run(transfer.id)
                }
                self?.runningCount -= 1
            }
            id = transfer.id
        }
        onChange?()
        return id
    }

    /// ユーザーが停止した。チップは出さない。写真に追加し始めていたら停止しない。
    public func stop(_ id: Transfer.ID) {
        guard let transfer = transfer(id), transfer.isStoppable else { return }
        cancel(id)
        onChange?()
    }

    /// ビューアを閉じたため、共有のためにダウンロード中のものを停止する。保存も求めていれば、保存のためにダウンロードし続ける。
    /// チップに出していたものは、停止したことを`shareStopped`で通知する。
    /// - Parameter shouldStop: 停止する対象。Macではビューアを別々のウィンドウで開くため、閉じたビューアで開始したものだけを停止する。
    public func stopSharing(where shouldStop: (Transfer) -> Bool = { _ in true }) {
        let stopped = dropSharing(where: shouldStop)
        onChange?()
        for transfer in stopped where transfer.isVisible {
            onEvent?(.shareStopped(transfer))
        }
    }

    /// `shouldDrop`に当てはまるものから、共有を外す。ほかに求めている操作がなければ止める。外したものを返す。
    @discardableResult
    private func dropSharing(where shouldDrop: (Transfer) -> Bool) -> [Transfer] {
        var dropped: [Transfer] = []
        for transfer in transfers where transfer.purposes.contains(.share) && !transfer.isFinishing && shouldDrop(transfer) {
            dropped.append(transfer)
            if transfer.purposes == [.share] {
                cancel(transfer.id)
            } else if let index = transfers.firstIndex(where: { $0.id == transfer.id }) {
                transfers[index].purposes.remove(.share)
            }
        }
        return dropped
    }

    private func cancel(_ id: Transfer.ID) {
        tasks.removeValue(forKey: id)?.cancel()
        transfers.removeAll { $0.id == id }
    }

    private func run(_ id: Transfer.ID) async {
        guard let url = transfer(id)?.target.url else { return }
        let file: URL
        do {
            file = try await fetch(url) { [weak self] fraction in
                self?.update(id) { $0.fraction = fraction }
            }
        } catch {
            finish(id) { .failed($0, purpose: $0.purposes.contains(.save) ? .save : .share, .download(error)) }
            return
        }
        guard var transfer = transfer(id) else { return }
        if transfer.purposes.contains(.share) {
            transfer.purposes.remove(.share)
            if transfer.purposes.isEmpty {
                finish(id) { _ in .shareReady(transfer, file: file) }
                return
            }
            update(id) { $0.purposes.remove(.share) }
            onEvent?(.shareReady(transfer, file: file))
        }
        update(id) { $0.isFinishing = true }
        do {
            try await saveToPhotos(file)
            finish(id) { .saved($0) }
        } catch {
            finish(id) { .failed($0, purpose: .save, .save(error)) }
        }
    }

    private func update(_ id: Transfer.ID, _ change: (inout Transfer) -> Void) {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return }
        change(&transfers[index])
        onChange?()
    }

    /// 外してから通知する。停止後に届いた結果は破棄する。
    private func finish(_ id: Transfer.ID, event: (Transfer) -> Event) {
        guard let transfer = transfer(id) else { return }
        tasks[id] = nil
        transfers.removeAll { $0.id == id }
        onEvent?(event(transfer))
        onChange?()
    }
}

/// チップに出す、ダウンロード中の情報。仕様はdocs/notices.mdの「複数のダウンロード」にある。
public enum MediaTransferChip: Equatable {
    /// 1件の進捗を出し、ほかを件数で添える。
    case single(MediaTransfers.Transfer, others: Int)
    /// 個別の進捗は出さず、件数だけを出す。
    case count(Int)

    /// ビューアのチップ。現在見ている添付ファイルの進捗を出し、ほかは件数で添える。現在見ているものがなければ件数だけを出す。
    /// - Parameter currentURL: 現在見ている添付ファイルのURL。
    public static func viewer(_ transfers: [MediaTransfers.Transfer], currentURL: URL?) -> MediaTransferChip? {
        let visible = transfers.filter(\.isVisible)
        guard !visible.isEmpty else { return nil }
        if let current = visible.last(where: { $0.target.url == currentURL }) {
            return .single(current, others: visible.count - 1)
        }
        return .count(visible.count)
    }

    /// ビューアを閉じたあとのタイムラインのチップ。1件なら進捗を、2件以上なら件数を出す。
    public static func timeline(_ transfers: [MediaTransfers.Transfer]) -> MediaTransferChip? {
        let visible = transfers.filter(\.isVisible)
        switch visible.count {
        case 0: return nil
        case 1: return .single(visible[0], others: 0)
        default: return .count(visible.count)
        }
    }
}
