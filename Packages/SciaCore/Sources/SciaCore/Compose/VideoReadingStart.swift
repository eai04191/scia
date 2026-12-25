import AVFoundation
import os
import Synchronization

/// 動画の書き出しを組んで読み出しを始め、`AVAssetReader.startReading()`が戻るまで待つ。
///
/// `startReading()`は戻るまでスレッドを塞ぎ、その間は取り消しも失敗も見られない。音声を読むときは、OSの音声の処理が応答しなければ戻らない。
/// 専用のキューで呼び、上限を過ぎるか取り消されたら、戻るのを待たずに終わる。あとから戻ったら、そこで読み出しをやめる。
struct VideoReadingStart: Sendable {
    /// 音声を読むときに、戻るのを待つ長さ。
    var audioLimit: Duration = ResponseWait.limit
    var startReading: @Sendable (AVAssetReader) -> Bool = { $0.startReading() }

    private static let logger = SciaLog.logger(category: "compose")

    /// 読み出しを始めた書き出しを返す。始められないか上限を過ぎたら、`MediaReencodingError.videoFailed`を投げる。
    /// - Parameter prepare: 書き出しを組む。組んだものはスレッドの間で共有できないので、読み出しを始めるのと同じキューで呼び、始めたあとで呼び出し元に渡す。
    func run(clock: any Clock<Duration>, prepare: @escaping @Sendable () async throws -> sending VideoReencoder.Pipeline) async throws -> sending VideoReencoder.Pipeline {
        // 戻るのと、待つのをやめるのが重なっても、先に取り出したほうだけが結果を決める。
        let waiting = Mutex<CheckedContinuation<VideoReencoder.Pipeline, any Error>?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiting.withLock { $0 = continuation }
                // 待ち始める前に取り消されていたら、`onCancel`はもう呼ばれている。
                guard !Task.isCancelled else {
                    waiting.withLock { $0.take() }?.resume(throwing: CancellationError())
                    return
                }
                Task(executorPreference: QueueExecutor(label: "net.mizle.scia.video-reading-start")) {
                    do {
                        let pipeline = try await prepare()
                        guard waiting.withLock({ $0 != nil }) else { return }
                        let elapsed = stopwatch(on: clock)
                        let limit = pipeline.audio == nil ? nil : audioLimit
                        let timeout = Task {
                            guard let limit else { return }
                            try await clock.sleep(for: limit)
                            guard let continuation = waiting.withLock({ $0.take() }) else { return }
                            Self.logger.error("video reading did not start ms=\(elapsed() / .milliseconds(1), format: .fixed(precision: 0), privacy: .public)")
                            continuation.resume(throwing: MediaReencodingError.videoFailed)
                        }
                        let hasStarted = startReading(pipeline.reader)
                        timeout.cancel()
                        guard let continuation = waiting.withLock({ $0.take() }) else {
                            pipeline.reader.cancelReading()
                            return
                        }
                        Self.logger.info("video reading started=\(hasStarted, privacy: .public) ms=\(elapsed() / .milliseconds(1), format: .fixed(precision: 0), privacy: .public)")
                        if hasStarted {
                            continuation.resume(returning: pipeline)
                        } else {
                            continuation.resume(throwing: MediaReencodingError.videoFailed)
                        }
                    } catch {
                        waiting.withLock { $0.take() }?.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            waiting.withLock { $0.take() }?.resume(throwing: CancellationError())
        }
    }
}

/// 専用のキューで`Task`を走らせる。スレッドを塞ぐ呼び出しで、Swiftの並行処理が使うスレッドを塞がないようにする。
private final class QueueExecutor: TaskExecutor {
    private let queue: DispatchQueue

    init(label: String) {
        queue = DispatchQueue(label: label, qos: .userInitiated)
    }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { [self] in job.runSynchronously(on: asUnownedTaskExecutor()) }
    }
}
