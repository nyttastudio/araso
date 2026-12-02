#if canImport(Darwin)
import Foundation
import Testing
@testable import ArasoCore

/// Google Japanese Input's converter, through a fake of its session protocol; the tests that ask
/// the real one do nothing where it isn't installed.
@MainActor @Suite struct GoogleConverterTests {
    @Test func protobufRoundTrip() throws {
        var writer = Protobuf.Writer()
        writer.varint(1, 300)
        writer.string(2, "今日は")
        writer.group(3) { $0.varint(4, UInt64(bitPattern: -2)) }
        writer.message(5) { $0.string(1, "x") }
        let fields = try #require(Protobuf.fields(writer.bytes))
        #expect(fields.map(\.number) == [1, 2, 3, 5])
        #expect(fields[0].varint == 300)
        #expect(fields[1].string == "今日は")
        #expect(fields[2].fields?.first?.varint.map { Int64(bitPattern: $0) } == -2)
        #expect(fields[3].fields?.first?.string == "x")
    }

    @Test func brokenRepliesAreRejected() {
        #expect(Mozc.Output([]) == nil)
        #expect(Protobuf.fields([0x12, 0x05, 0x61]) == nil) // longer than what's left
        #expect(Protobuf.fields([0x1b, 0x08, 0x01]) == nil) // a group never closed
        #expect(Protobuf.fields([0x08, 0xff, 0xff]) == nil) // a varint cut short
    }

    @Test func conversionThenItsFirstClause() throws {
        let mozc = FakeMozc()
        mozc.clauses["きょうはいいてんき"] = [("きょうは", ["今日は", "京は"]), ("いいてんき", ["いい天気"])]
        mozc.suggestions["きょうはいいてんき"] = [("今日はいい天気", ""), ("今日はいい天気だ", "きょうはいいてんきだ")]
        let converter = try #require(GoogleJapaneseConverter(transport: mozc))
        let candidates = converter.candidates(for: "きょうはいいてんき")
        #expect(candidates.map(\.text) == ["今日はいい天気", "今日はいい天気だ", "今日は", "京は",
                                           "きょうはいいてんき", "キョウハイイテンキ"])
        #expect(candidates.map(\.kanaCount) == [9, 9, 4, 4, 9, 9])
        #expect(candidates.map(\.isPrediction) == [false, true, false, false, false, false])
        #expect(mozc.composition == nil)
    }

    @Test func englishStaysAsTyped() throws {
        let mozc = FakeMozc()
        mozc.clauses["googleで"] = [("google", ["Google"]), ("で", ["で"])]
        let converter = try #require(GoogleJapaneseConverter(transport: mozc))
        #expect(converter.candidates(for: "googleで").first?.text == "googleで")
    }

    @Test func aLostSessionIsMadeAgain() throws {
        let mozc = FakeMozc()
        let converter = try #require(GoogleJapaneseConverter(transport: mozc))
        mozc.session += 1 // the converter restarted
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
        #expect(mozc.sessionsMade == 2)
    }

    @Test func learningCommitsTheChoiceInTheConverter() throws {
        let mozc = FakeMozc()
        mozc.clauses["きょうはいいてんき"] = [("きょうは", ["今日は", "京は"]), ("いいてんき", ["いい天気"])]
        mozc.clauses["きょうは"] = [("きょうは", ["今日は", "京は"])]
        mozc.whole["きょうはいい"] = ["今日はいい", "京はいい"]
        mozc.clauses["きょうはいい"] = [("きょうは", ["今日は", "京は"]), ("いい", ["いい"])]
        mozc.suggestions["ゆーちゅ"] = [("YouTube", "ゆーちゅーぶ")]
        let converter = try #require(GoogleJapaneseConverter(transport: mozc))
        // The conversion as it is.
        converter.learn(ConversionCandidate(text: "今日はいい天気", kanaCount: 9), for: "きょうはいいてんき")
        // A first clause, for its own reading.
        converter.learn(ConversionCandidate(text: "京は", kanaCount: 4), for: "きょうはいいてんき")
        // Two clauses grown into one.
        converter.learn(ConversionCandidate(text: "京はいい", kanaCount: 6), for: "きょうはいいてんき")
        // A completion.
        converter.learn(ConversionCandidate(text: "YouTube", kanaCount: 4, isPrediction: true), for: "ゆーちゅ")
        // Not the converter's: nothing.
        converter.learn(ConversionCandidate(text: "京都", kanaCount: 4), for: "きょうは")
        _ = converter.candidates(for: "きょうは")
        #expect(mozc.committed == ["今日はいい天気", "京は", "京はいい", "YouTube"])
        #expect(mozc.composition == nil)
    }

    @Test func realConverter() throws {
        guard let converter = GoogleJapaneseConverter() else { return }
        let candidates = converter.candidates(for: "きょうはいいてんき")
        #expect(candidates.first?.kanaCount == 9)
        #expect(candidates.contains { $0.kanaCount == 4 })
        #expect(converter.candidates(for: "きょうはgoogleでけんさく").first?.text.contains("google") == true)
        #expect(converter.candidates(for: "しょう").count > 100)
    }

    /// Teaches Google Japanese Input itself, so only with ARASO_GOOGLE_LEARN=1, and puts the first
    /// candidate back first after.
    @Test func realConverterLearns() throws {
        guard ProcessInfo.processInfo.environment["ARASO_GOOGLE_LEARN"] == "1",
              let converter = GoogleJapaneseConverter() else { return }
        let reading = "ぬえ"
        let before = converter.candidates(for: reading).filter { $0.kanaCount == 2 && !$0.isPrediction }
        let first = try #require(before.first), second = try #require(before.dropFirst().first)
        converter.learn(second, for: reading)
        #expect(converter.candidates(for: reading).first?.text == second.text)
        converter.learn(first, for: reading)
        #expect(converter.candidates(for: reading).first?.text == first.text)
    }
}

/// Mozc's converter as far as `GoogleJapaneseConverter` uses it. A reading converts to the clauses
/// in `clauses` (else one clause, its candidates from `whole` or the reading itself); the virtual →
/// joins the first two, with the candidates in `whole`.
@MainActor
final class FakeMozc: MozcTransport {
    var clauses: [String: [(key: String, words: [String])]] = [:]
    var whole: [String: [String]] = ["へんかん": ["変換", "返還"]]
    var suggestions: [String: [(value: String, key: String)]] = [:]
    var session: UInt64 = 1
    private(set) var sessionsMade = 0
    private(set) var committed: [String] = []
    private(set) var composition: String?
    private var segments: [(key: String, value: String, words: [String])] = []

    func call(_ request: [UInt8], timeout: Int32) -> [UInt8]? {
        guard let input = Protobuf.fields(request) else { return nil }
        let type = input.first { $0.number == 1 }?.varint
        let key = input.first { $0.number == 3 }?.fields
        let command = input.first { $0.number == 4 }?.fields
        var out = Protobuf.Writer()
        if type == Mozc.Command.createSession.rawValue {
            sessionsMade += 1
            out.varint(1, session)
            return out.bytes
        }
        guard input.first(where: { $0.number == 2 })?.varint == session else {
            out.varint(11, 1)
            return out.bytes
        }
        out.varint(1, session)
        if let text = key?.first(where: { $0.number == 5 })?.string {
            composition = text
            segments = []
            list(&out, (suggestions[text] ?? []).map { ($0.value, $0.key) }, category: 2)
        } else if let special = key?.first(where: { $0.number == 3 })?.varint, let text = composition {
            if special == Mozc.SpecialKey.space.rawValue {
                segments = (clauses[text] ?? [(text, whole[text] ?? [text])]).map { ($0.key, $0.words[0], $0.words) }
            } else if special == Mozc.SpecialKey.virtualRight.rawValue, segments.count > 1 {
                let key = segments[0].key + segments[1].key
                let words = whole[key] ?? [segments[0].value + segments[1].value]
                segments = [(key, words[0], words)] + segments.dropFirst(2)
            }
            show(&out)
        } else if let kind = command?.first(where: { $0.number == 1 })?.varint {
            let id = command?.first { $0.number == 2 }?.varint.map { Int(Int64(bitPattern: $0)) }
            switch Mozc.SessionCommand(rawValue: kind) {
            case .revert:
                // With nothing typed, REVERT takes back the last commit.
                if composition == nil, !committed.isEmpty { committed.removeLast() }
                composition = nil
                segments = []
            case .selectCandidate:
                if let id, !segments.isEmpty, segments[0].words.indices.contains(id) { segments[0].value = segments[0].words[id] }
                show(&out)
            case .submit:
                committed.append(segments.map(\.value).joined())
                composition = nil
                segments = []
            case .submitCandidate:
                if let text = composition, let id, let suggestion = suggestions[text], suggestion.indices.contains(id) {
                    committed.append(suggestion[id].value)
                }
                composition = nil
            default: break
            }
        }
        return out.bytes
    }

    private func show(_ out: inout Protobuf.Writer) {
        out.message(5) { preedit in
            preedit.varint(1, 0)
            for (i, segment) in segments.enumerated() {
                preedit.group(2) {
                    $0.varint(3, i == 0 ? 2 : 1)
                    $0.string(4, segment.value)
                    $0.varint(5, UInt64(segment.value.count))
                    $0.string(6, segment.key)
                }
            }
        }
        if let first = segments.first { list(&out, first.words.map { ($0, "") }, category: 0) }
    }

    private func list(_ out: inout Protobuf.Writer, _ words: [(value: String, key: String)], category: UInt64) {
        out.message(14) { list in
            for (id, word) in words.enumerated() {
                list.message(2) {
                    $0.varint(1, UInt64(id))
                    $0.string(3, word.key)
                    $0.string(4, word.value)
                }
            }
            list.varint(3, category)
        }
    }
}

#endif
