import Foundation
import os
import SciaCore
import UIKit

/// 端末で描けるアイコンだけを、アイコンのピッカーに並べる（docs/symbol-picker.md）。
/// アプリに入れたデータには、データを作ったmacOSにあるすべてのアイコンが入るので、端末のiOSバージョンで使えないアイコンと、`UIImage(systemName:)`で描けないアイコンを除く。
/// 描けるかを確認するのは、最初にアイコンのピッカーを開いたときの一度だけにし、バックグラウンドで行う。シミュレーターでは、メインスレッドで6634個を確認すると1.1秒止まった。
@MainActor
enum SymbolAvailability {
    private static var checked: [PaletteSymbol]?
    private static var checking: Task<[PaletteSymbol], Never>?
    private static let logger = SciaLog.logger(category: "symbolPicker")

    /// 描けると確認できたアイコン。確認を終えていなければ、端末のiOSバージョンで使えるアイコンを返し、バックグラウンドで確認を始める。
    static var symbols: [PaletteSymbol] {
        if let checked { return checked }
        startChecking()
        return SymbolPalette.available(SymbolCatalog.symbols, on: osVersion) { _ in true }
    }

    /// 描けると確かめ終えたアイコン。
    static func checkedSymbols() async -> [PaletteSymbol] {
        if let checked { return checked }
        return await startChecking().value
    }

    private static var osVersion: OperatingSystemVersion {
        ProcessInfo.processInfo.operatingSystemVersion
    }

    @discardableResult
    private static func startChecking() -> Task<[PaletteSymbol], Never> {
        if let checking { return checking }
        let task = Task(.withoutRequests) {
            let start = AppDependencies.mediaTime()
            let candidates = SymbolPalette.available(SymbolCatalog.symbols, on: osVersion) { _ in true }
            let drawable = await drawableNames(candidates.map(\.name))
            let symbols = SymbolPalette.available(candidates, on: osVersion) { drawable.contains($0) }
            let milliseconds = (AppDependencies.mediaTime() - start) * 1000
            logger.info("symbol availability checked: \(symbols.count, privacy: .public)/\(candidates.count, privacy: .public) in \(milliseconds, format: .fixed(precision: 1), privacy: .public)ms")
            checked = symbols
            return symbols
        }
        checking = task
        return task
    }

    /// `UIImage(systemName:)`で描ける名前。名前を分割して、並列に確認する。
    nonisolated private static func drawableNames(_ names: [String]) async -> Set<String> {
        await withTaskGroup(of: [String].self) { group in
            let chunkSize = max(1, (names.count + chunkCount - 1) / chunkCount)
            for start in stride(from: 0, to: names.count, by: chunkSize) {
                let chunk = Array(names[start ..< min(start + chunkSize, names.count)])
                group.addTask { chunk.filter { UIImage(systemName: $0) != nil } }
            }
            var drawable = Set<String>()
            for await names in group {
                drawable.formUnion(names)
            }
            return drawable
        }
    }

    nonisolated private static let chunkCount = 8
}
