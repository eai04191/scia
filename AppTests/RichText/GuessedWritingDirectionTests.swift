import Foundation
import NaturalLanguage
import Testing
@testable import Scia

@Suite(.failureState)
struct GuessedWritingDirectionTests {
    @Test func concurrentQueriesMatchIndependentRecognition() async {
        let texts = ["こんにちは。今日の天気は晴れです。", "Hello, this is a sentence written in English.", "مرحبا بالعالم", "שלום עולם", "12345", "", "https://example.com/a", "短い名前", "Привет мир", "Bonjour tout le monde", "한국어 문장입니다"]
        let samples = (0..<5).flatMap { index in texts.map { "\($0) \(index)" } }
        let expected = samples.map { sample in
            NLLanguageRecognizer.dominantLanguage(for: sample).map {
                Locale.Language(identifier: $0.rawValue).characterDirection == .rightToLeft
            } ?? false
        }
        await withTaskGroup(of: Void.self) { group in
            for (sample, direction) in zip(samples, expected) {
                group.addTask {
                    #expect(GuessedWritingDirection.isRightToLeft(sample) == direction)
                }
            }
        }
        for (sample, direction) in zip(samples.reversed(), expected.reversed()) {
            #expect(GuessedWritingDirection.isKnown(sample))
            #expect(GuessedWritingDirection.isRightToLeft(sample) == direction)
        }
    }
}
