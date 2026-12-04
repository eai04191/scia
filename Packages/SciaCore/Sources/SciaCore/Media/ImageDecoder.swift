public import CoreGraphics
public import Foundation
import ImageIO
import Synchronization

/// 画像を、描画サイズまで縮小してデコードする。アバター、添付ファイル、絵文字、投稿欄のローカルファイル、プロフィール画像のトリミング、送信前の再書き出しで、同じ読み込み方をする。
/// 元のサイズままデコードすると、大きな写真では時間がかかりメモリも消費するため、ImageIOのサムネイル生成関数で長辺が`maxPixelSize`以下になるように読み込む。
/// 向きは画素に反映し、描画時にデコードし直さないよう、ここでデコードしておく。
///
/// デコードは、Swift Concurrencyの協調スレッドやGCDのグローバルキューではなく、`run`の専用シリアルキューで行う。
/// AV1をハードウェアデコードできない端末（シミュレーター、A17 ProとM3より前のチップ）では、AVIFをソフトウェアデコーダー（AV1SW）が読み込む。
/// シミュレーターで協調スレッドからAVIFを64枚同時に読み込むと、協調スレッド10本がすべてAV1SW内の`pthread_cond_wait`で待ったまま10分以上進まなかった。
/// AV1SWの処理を実行中のスレッドはなく、ジョブを待つGCDスレッドが空いていた。AV1SWは`dispatch_get_global_queue`と`dispatch_group_async`を使うため、
/// グローバルキューへ投入したジョブを待っていて、そのジョブにスレッドが割り当てられないのだと推測している。
/// グローバルキューから読み込んでも同様に停止し、1枚ずつ別のシリアルキューから読み込むと、64枚同時でも1.4秒で完了した。
///
/// `AnimatedImage`と違って、元サイズの上限は設けない。サムネイル生成関数は原寸でデコードしないため。
/// 16000×16000ピクセル（原寸でデコードすると約1GB）の単色画像を、MacのImageIOで長辺96ピクセルに縮小して読み込んだときの最大メモリは、
/// PNGで32MB、JPEGで50MB、HEICで21MBだった。GIFは読み込まずにnilを返した。実機では計測していない。
/// `AnimatedImage`はフレームを前のフレームと合成するために原寸でデコードするため、上限が必要になる。
public enum ImageDecoder {
    public enum DynamicRange: Sendable {
        /// HDR画像はゲインマップを使ってHDRのままデコードする。指定しないとSDRにデコードされ、HDR描画の設定にしても明るくならない。
        /// どの程度の明るさで描画するかは、画面ごとのtraitで決める。
        case high
        /// SDRでデコードする。再書き出しして送信する画像に使う。
        case standard
    }

    /// `source`の`index`番目のフレームを縮小してデコードする。読み込めなければnil。`run`内で呼ぶ。
    static func thumbnail(of source: CGImageSource, at index: Int = 0, maxPixelSize: Int, dynamicRange: DynamicRange) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if dynamicRange == .high {
            options[kCGImageSourceDecodeRequest] = kCGImageSourceDecodeToHDR
        }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    public static func thumbnail(of data: Data, maxPixelSize: Int, dynamicRange: DynamicRange) async -> CGImage? {
        await run { CGImageSourceCreateWithData(data as CFData, nil).flatMap { thumbnail(of: $0, maxPixelSize: maxPixelSize, dynamicRange: dynamicRange) } }
    }

    /// 高さを`height`ピクセルに揃えて縮小するときの、長辺の上限（`maxPixelSize`に渡す値）。行の高さに合わせて描画する絵文字に使う。
    /// 長辺で縮小すると横長の画像は高さが足りずにぼけるため、高さで決める。極端に横長な画像でメモリを使いすぎないよう、幅は高さの`maxAspectRatio`倍で止める。
    /// サイズを読み込めなければ`height`を返す。
    public static func maxPixelSize(forHeight height: Int, of data: Data, maxAspectRatio: Double = 8) -> Int {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? Int,
              var sourceHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, sourceHeight > 0
        else { return height }
        // orientation 5〜8は90°回転するため、描画時の縦横が入れ替わる。
        if let orientation = properties[kCGImagePropertyOrientation] as? UInt32, orientation >= 5 {
            swap(&width, &sourceHeight)
        }
        return maxPixelSize(forHeight: height, width: width, height: sourceHeight, maxAspectRatio: maxAspectRatio)
    }

    /// 描画する向きに補正したサイズが`width`×`sourceHeight`の画像の、高さを`height`ピクセルに揃えて縮小するときの長辺の上限。
    public static func maxPixelSize(forHeight height: Int, width: Int, height sourceHeight: Int, maxAspectRatio: Double = 8) -> Int {
        let aspectRatio = min(max(Double(width) / Double(sourceHeight), 1), maxAspectRatio)
        return Int((Double(height) * aspectRatio).rounded(.up))
    }

    public static func thumbnail(ofFile url: URL, maxPixelSize: Int, dynamicRange: DynamicRange) async -> CGImage? {
        await run { CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { thumbnail(of: $0, maxPixelSize: maxPixelSize, dynamicRange: dynamicRange) } }
    }

    /// ImageIOで画像をデコードする`body`を、専用のシリアルキューで実行する。
    /// 同時実行数は、協調スレッドでデコードしていたときの同時数（協調スレッド数と同じCPUコア数）までにし、デコードに使う最大メモリを従来と変えない。
    /// `body`は呼び出し元タスクの優先度で実行される。待機中にキャンセルされても、デコードは中断しない。
    /// - Parameter work: デコードの種類。アニメーション画像のフレームは、1枚画像を待たせない（`DecodeWork`）。
    static func run<T: Sendable>(_ work: DecodeWork = .image, _ body: @escaping @Sendable () -> T) async -> T {
        let qos = DispatchQoS(qosClass: DispatchQoS.QoSClass(rawValue: qos_class_t(rawValue: UInt32(Task.currentPriority.rawValue))) ?? .default, relativePriority: 0)
        return await queues.run(work, qos: qos, body)
    }

    private static let queues = DecodeQueues(count: ProcessInfo.processInfo.activeProcessorCount)

    /// デコードキューごとの、待機中または実行中のデコード数。待機がハングしたテストで、デコードが詰まっているかを確認する。
    static func queueState() -> String {
        queues.state()
    }
}

/// デコードの種類。
enum DecodeWork: Sendable {
    /// 1枚の画像。空いた枠を埋める画像で、縮小して読み込むため短時間で済む。
    case image
    /// アニメーション画像のフレーム。全フレームをデコードするため時間がかかり、完了までは1枚画像で描画できている。
    case frames
}

/// デコードに使うシリアルキュー。デコードを待機列に並べ、空いたキューが列から取り出して実行する。1枚画像をアニメーション画像のフレームの後ろで待たせない。
///
/// 空いたキューは、1枚画像をアニメーション画像のフレームより先に取り出す。キューの前半は1枚画像だけを取り、フレームは後半のキューだけが取る。
/// iPhone 16 Proで絵文字ピッカー（約6000個、うちアニメーション約1100個）をスクロールすると、1枚のデコード自体は中央値0.9msなのに、
/// アニメーション絵文字のフレームと同じキューを共有してキュー待機時間の中央値が670msになり、絵文字の枠が空いたまま見えていたため。
///
/// 投入先のキューを事前に決めない。決めてしまうと、指定先のキューで長いデコード（大きな写真やフレーム）が走っている間、ほかのキューが空いていても待つことになるため。
/// キューは協調スレッドで貸し借りしない。返却と借用のたびに協調スレッドの順番を待ち、同じ端末で協調スレッドへの移行に中央値3ms、
/// 上位10%（遅い側）で22msかかっており、キューの半分を1枚画像に残してもキュー待機時間の中央値が391msあった。
final class DecodeQueues: Sendable {
    private struct Job {
        let qos: DispatchQoS
        let body: @Sendable () -> Void
    }

    private struct State {
        var images: [Job] = []
        var frames: [Job] = []
        /// キューごとに、デコードを実行中か。
        var busy: [Bool]
    }

    private let queues: [DispatchQueue]
    private let shared: Mutex<State>
    /// フレームを取るキューの開始インデックス。それより前は1枚画像だけを取る。キューが1本しかなければ0で、分割しない。
    private let framesStart: Int

    init(count: Int) {
        let count = max(count, 1)
        queues = (0..<count).map { DispatchQueue(label: "net.mizle.scia.image-decode.\($0)") }
        shared = Mutex(State(busy: Array(repeating: false, count: count)))
        framesStart = count / 2
    }

    func run<T: Sendable>(_ work: DecodeWork, qos: DispatchQoS, _ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let job = Job(qos: qos) { continuation.resume(returning: body()) }
            let started: (Int, Job)? = shared.withLock { state in
                switch work {
                case .image:
                    state.images.append(job)
                case .frames:
                    state.frames.append(job)
                }
                // 空いたキューのうち、今並べたデコードを取れるものを実行する。取れるのが先に並んだデコードなら、そちらを実行する。
                for index in state.busy.indices where !state.busy[index] {
                    if let next = Self.take(for: index, framesStart: framesStart, from: &state) {
                        state.busy[index] = true
                        return (index, next)
                    }
                }
                return nil
            }
            if let (index, next) = started {
                start(next, on: index)
            }
        }
    }

    /// `index`のキューが次に取るデコード。1枚画像を先に取り、フレームは後半のキューだけが取る。
    private static func take(for index: Int, framesStart: Int, from state: inout State) -> Job? {
        if !state.images.isEmpty {
            return state.images.removeFirst()
        }
        if index >= framesStart, !state.frames.isEmpty {
            return state.frames.removeFirst()
        }
        return nil
    }

    /// `job`を`index`のキューで実行し、終えたら列から次を取る。取るものがなければキューを空き状態にする。
    /// `index`のキューは実行中フラグを立ててあるため、他から処理が投入されない。
    private func start(_ job: Job, on index: Int) {
        queues[index].async(qos: job.qos, flags: .enforceQoS) { [self] in
            job.body()
            let next: Job? = shared.withLock { state in
                let next = Self.take(for: index, framesStart: framesStart, from: &state)
                state.busy[index] = next != nil
                return next
            }
            if let next {
                start(next, on: index)
            }
        }
    }

    func state() -> String {
        shared.withLock { state in
            "decodeQueues busy: \(state.busy.filter(\.self).count) waiting images: \(state.images.count) frames: \(state.frames.count)"
        }
    }
}
