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
        // A session and a broken preedit, result or candidate list: not a reading with no conversion.
        #expect(Mozc.Output([0x08, 0x01, 0x2a, 0x01, 0xff]) == nil)
        #expect(Mozc.Output([0x08, 0x01, 0x22, 0x01, 0xff]) == nil)
        #expect(Mozc.Output([0x08, 0x01, 0x72, 0x01, 0xff]) == nil)
        #expect(Mozc.Output([0x08, 0x01, 0x2a, 0x02, 0x12, 0x00]) != nil) // an empty segment
    }

    @Test func conversionThenItsFirstClause() throws {
        let mozc = FakeMozc()
        mozc.clauses["きょうはいいてんき"] = [("きょうは", ["今日は", "京は"]), ("いいてんき", ["いい天気"])]
        mozc.suggestions["きょうはいいてんき"] = [("今日はいい天気", ""), ("今日はいい天気だ", "きょうはいいてんきだ")]
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: nil)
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
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: nil)
        #expect(converter.candidates(for: "googleで").first?.text == "googleで")
    }

    @Test func aLostSessionIsMadeAgain() throws {
        let mozc = FakeMozc()
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: nil)
        mozc.session += 1 // the converter restarted
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
        #expect(mozc.sessionsMade == 2)
    }

    @Test func learningCommitsTheChoiceInTheConverter() throws {
        let mozc = FakeMozc()
        mozc.clauses["きょうはいいてんき"] = [("きょうは", ["今日は", "京は"]), ("いいてんき", ["いい天気"])]
        mozc.clauses["きょうは"] = [("きょうは", ["今日は", "京は"])]
        mozc.clauses["きょうはいい"] = [("きょうは", ["今日は", "京は"]), ("いい", ["いい"])]
        mozc.suggestions["ゆーちゅ"] = [("YouTube", "ゆーちゅーぶ")]
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: nil)
        // The conversion as it is.
        converter.learn(ConversionCandidate(text: "今日はいい天気", kanaCount: 9), for: "きょうはいいてんき")
        // A first clause, for its own reading.
        converter.learn(ConversionCandidate(text: "京は", kanaCount: 4), for: "きょうはいいてんき")
        // What the converter reads as two clauses: nothing, as growing one would teach it the boundary.
        converter.learn(ConversionCandidate(text: "京はいい", kanaCount: 6), for: "きょうはいいてんき")
        // A completion.
        converter.learn(ConversionCandidate(text: "YouTube", kanaCount: 4, isPrediction: true), for: "ゆーちゅ")
        // Not the converter's: nothing.
        converter.learn(ConversionCandidate(text: "京都", kanaCount: 4), for: "きょうは")
        // Nothing typed: no REVERT, which would take back the last commit.
        _ = converter.candidates(for: "きょうは")
        #expect(mozc.committed == ["今日はいい天気", "京は", "YouTube"])
        #expect(mozc.composition == nil)
    }

    /// A converter that stops answering costs one timeout: that key and the next ones for `pause`
    /// get macOS's candidates without asking it, and it is asked again after.
    @Test func macOSConvertsWhileItDoesntAnswer() throws {
        let mozc = FakeMozc()
        let apple = RecordingConverter()
        var clock = Date(timeIntervalSince1970: 0)
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: apple)
        converter.now = { clock }
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")

        mozc.down = true
        let calls = mozc.calls
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        #expect(mozc.calls == calls + 1)
        #expect(mozc.timeouts == [GoogleJapaneseConverter.timeout, GoogleJapaneseConverter.startTimeout])

        mozc.down = false
        clock += GoogleJapaneseConverter.pause - 1
        let fallen = converter.candidates(for: "かんじ")
        #expect(fallen.map(\.text) == ["macOS かんじ"])
        converter.learn(try #require(fallen.first), for: "かんじ")
        #expect(converter.moreCandidates(for: "かんじ").map(\.text) == ["more かんじ"])
        #expect(mozc.calls == calls + 1)
        #expect(apple.learned == ["macOS かんじ"])

        clock += 2
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
        #expect(converter.moreCandidates(for: "へんかん").isEmpty)
    }

    /// Not running when Araso starts and not up within `startTimeout`: macOS's until the pause ends.
    @Test func startsOnMacOSWhenItDoesntAnswerAtFirst() {
        let mozc = FakeMozc()
        mozc.down = true
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        #expect(mozc.calls == 1)
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        #expect(mozc.calls == 1)
    }

    /// A commit whose reply was lost may have happened: the session is dropped, never sent a REVERT
    /// with nothing typed, which would take that commit back.
    @Test func aLostReplyDropsTheSession() {
        let mozc = FakeMozc()
        var clock = Date(timeIntervalSince1970: 0)
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        converter.now = { clock }
        _ = converter.candidates(for: "へんかん")
        mozc.loseCommitReply = true
        let sessions = mozc.sessionsMade
        converter.learn(ConversionCandidate(text: "返還", kanaCount: 4), for: "へんかん")
        clock += GoogleJapaneseConverter.pause + 1
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
        #expect(mozc.sessionsMade == sessions + 1)
        #expect(mozc.committed == ["返還"])
    }

    /// A converter that answers but refuses every session, even a new one, is as good as down.
    @Test func macOSConvertsWhileItRefusesSessions() {
        let mozc = FakeMozc()
        var clock = Date(timeIntervalSince1970: 0)
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        converter.now = { clock }
        mozc.refuse = true
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        let calls = mozc.calls
        #expect(converter.candidates(for: "かんじ").map(\.text) == ["macOS かんじ"])
        #expect(mozc.calls == calls)

        mozc.refuse = false
        clock += GoogleJapaneseConverter.pause + 1
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
    }

    /// Sessions made but every request refused, the new session's too: the retry's end pauses it.
    @Test func macOSConvertsWhileItRefusesRequests() {
        let mozc = FakeMozc()
        var clock = Date(timeIntervalSince1970: 0)
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        converter.now = { clock }
        mozc.refuseRequests = true
        let sessions = mozc.sessionsMade
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        #expect(mozc.sessionsMade == sessions + 1)
        let calls = mozc.calls
        #expect(converter.candidates(for: "かんじ").map(\.text) == ["macOS かんじ"])
        #expect(mozc.calls == calls)

        mozc.refuseRequests = false
        clock += GoogleJapaneseConverter.pause + 1
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
    }

    /// Replies it reads nothing from (the preedit under another field number) are as good as none.
    @Test func macOSConvertsWhenItsRepliesChange() {
        let mozc = FakeMozc()
        var clock = Date(timeIntervalSince1970: 0)
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        converter.now = { clock }
        mozc.preeditField = 99
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        let calls = mozc.calls
        #expect(converter.candidates(for: "かんじ").map(\.text) == ["macOS かんじ"])
        #expect(mozc.calls == calls)

        mozc.preeditField = 5
        clock += GoogleJapaneseConverter.pause + 1
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
    }

    /// A conversion of other keys than the reading (a digit's width) goes to macOS's for that
    /// reading only: the converter isn't paused.
    @Test func macOSConvertsWhatItReadsAsOtherKeys() {
        let mozc = FakeMozc()
        mozc.clauses["３じ"] = [("3じ", ["3時"])]
        let apple = RecordingConverter()
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: apple)
        let fallen = converter.candidates(for: "３じ")
        #expect(fallen.map(\.text) == ["macOS ３じ"])
        converter.learn(fallen[0], for: "３じ")
        #expect(apple.learned == ["macOS ３じ"])
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
    }

    /// Every session shares the converter, so a candidate is learned by the engine that gave it,
    /// whichever answered last (#136): Google's kept while another reading went to macOS's, and
    /// macOS's kept while Google answered another.
    @Test func eachCandidateGoesToTheEngineThatGaveIt() {
        let mozc = FakeMozc()
        mozc.clauses["３じ"] = [("3じ", ["3時"])]
        let apple = RecordingConverter()
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: apple)
        let google = converter.candidates(for: "へんかん")[1]
        let fallen = converter.candidates(for: "３じ")[0]
        #expect(google.text == "返還" && fallen.text == "macOS ３じ")
        converter.learn(google, for: "へんかん")
        #expect(mozc.committed == ["返還"] && apple.learned.isEmpty)
        #expect(converter.candidates(for: "へんかん").first?.text == "変換")
        converter.learn(fallen, for: "３じ")
        #expect(mozc.committed == ["返還"] && apple.learned == ["macOS ３じ"])
        // macOS's other homophones only for the reading it just gave, and its own.
        #expect(converter.moreCandidates(for: "３じ").isEmpty)
        _ = converter.candidates(for: "３じ")
        let more = converter.moreCandidates(for: "３じ")
        #expect(more.map(\.text) == ["more ３じ"])
        converter.learn(more[0], for: "３じ")
        #expect(apple.learned == ["macOS ３じ", "more ３じ"])
        #expect(mozc.committed == ["返還"])
    }

    /// Through two sessions, as two apps: a live candidate one shows while the other converts on
    /// macOS's, a clause resized onto Google's, and macOS's other homophones (#136).
    @Test func sessionsLearnWhereTheirCandidatesCameFrom() throws {
        let mozc = FakeMozc()
        mozc.whole["きょうは"] = ["今日は"]
        mozc.whole["きょうと"] = ["京都"]
        // Google reads きょうとに as other keys: macOS's converts it.
        mozc.clauses["きょうとに"] = [("きょうと", ["京都"]), ("ね", ["根"])]
        let apple = RecordingConverter()
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: apple)
        func session() -> (InputSession, FakeTextField) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-google-\(UUID().uuidString).json")
            let engine = DictionaryEngine(base: SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter),
                                          storeURL: url)
            return (InputSession(engine: engine, converter: converter, japaneseEnabled: true, liveConversion: true), FakeTextField())
        }
        func type(_ keys: String, _ s: InputSession, _ field: FakeTextField) {
            for ch in keys {
                let handled = ch.isLetter ? s.handle(.letter(ch), client: field) : s.handle(.printable(ch), client: field)
                if !handled { field.insertText(String(ch), replacing: nil) }
            }
        }
        let (a, fieldA) = session()
        let (b, fieldB) = session()

        type("kyouha", a, fieldA)
        #expect(fieldA.text == "今日は")
        type("kyoutoni ", b, fieldB)
        #expect(b.conversion?.candidates.first?.text == "macOS きょうとに")
        #expect(a.handle(.enter, client: fieldA))
        #expect(fieldA.text == "今日は")
        #expect(mozc.committed == ["今日は"] && apple.learned.isEmpty)

        // ← onto きょうと, which Google converts, then Return on its first clause.
        #expect(b.handle(.left, client: fieldB))
        #expect(b.conversion?.current.text == "京都")
        #expect(b.handle(.enter, client: fieldB))
        #expect(mozc.committed == ["今日は", "京都"] && apple.learned.isEmpty)
        #expect(b.handle(.enter, client: fieldB))
        #expect(fieldB.text == "京都に" && mozc.committed == ["今日は", "京都", "に"])

        type("kyoutoni ", b, fieldB)
        let more = try #require(b.conversion?.candidates.firstIndex { $0.text == "more きょうとに" })
        while b.conversion?.selected != more { b.handle(.printable(" "), client: fieldB) }
        #expect(b.handle(.enter, client: fieldB))
        #expect(apple.learned == ["more きょうとに"])
        #expect(mozc.committed == ["今日は", "京都", "に"])
    }

    @Test func startsOnMacOSWhenItRefusesTheFirstSession() {
        let mozc = FakeMozc()
        mozc.refuse = true
        let converter = GoogleJapaneseConverter(transport: mozc, fallback: RecordingConverter())
        #expect(converter.candidates(for: "へんかん").map(\.text) == ["macOS へんかん"])
        #expect(mozc.calls == 1)
    }

    @Test func realConverter() throws {
        guard let converter = GoogleJapaneseConverter(fallback: nil) else { return }
        let candidates = converter.candidates(for: "きょうはいいてんき")
        #expect(candidates.first?.kanaCount == 9)
        #expect(candidates.contains { $0.kanaCount < 9 })
        #expect(converter.candidates(for: "きょうはgoogleでけんさく").first?.text.contains("google") == true)
    }

    /// Teaches Google Japanese Input itself, so only with ARASO_GOOGLE_LEARN=1, and puts the first
    /// candidate back first after.
    @Test func realConverterLearns() throws {
        guard ProcessInfo.processInfo.environment["ARASO_GOOGLE_LEARN"] == "1",
              let converter = GoogleJapaneseConverter(fallback: nil) else { return }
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
/// in `clauses`, else one clause, its candidates from `whole` or the reading itself.
@MainActor
final class FakeMozc: MozcTransport {
    var clauses: [String: [(key: String, words: [String])]] = [:]
    var whole: [String: [String]] = ["へんかん": ["変換", "返還"]]
    var suggestions: [String: [(value: String, key: String)]] = [:]
    var session: UInt64 = 1
    /// Answers nothing, as a converter that hangs or is gone.
    var down = false
    /// Commits the next commit, but its reply never comes back.
    var loseCommitReply = false
    /// Answers every request, a new session's too, with a failure.
    var refuse = false
    /// Makes sessions, but answers every request in one with a failure.
    var refuseRequests = false
    /// Where the reply puts its preedit: anything but 5 is a protocol this doesn't read.
    var preeditField = 5
    private(set) var calls = 0
    private(set) var timeouts: Set<Int32> = []
    private(set) var sessionsMade = 0
    private(set) var committed: [String] = []
    private(set) var composition: String?
    private var segments: [(key: String, value: String, words: [String])] = []

    func call(_ request: [UInt8], timeout: Int32) -> [UInt8]? {
        calls += 1
        timeouts.insert(timeout)
        let commits = committed.count
        guard !down, let reply = answer(request) else { return nil }
        if loseCommitReply, committed.count > commits {
            loseCommitReply = false
            return nil
        }
        return reply
    }

    private func answer(_ request: [UInt8]) -> [UInt8]? {
        guard let input = Protobuf.fields(request) else { return nil }
        let type = input.first { $0.number == 1 }?.varint
        let key = input.first { $0.number == 3 }?.fields
        let command = input.first { $0.number == 4 }?.fields
        var out = Protobuf.Writer()
        if refuse {
            out.varint(11, 1)
            return out.bytes
        }
        if type == Mozc.Command.createSession.rawValue {
            sessionsMade += 1
            out.varint(1, session)
            return out.bytes
        }
        guard !refuseRequests, input.first(where: { $0.number == 2 })?.varint == session else {
            out.varint(11, 1)
            return out.bytes
        }
        out.varint(1, session)
        if let text = key?.first(where: { $0.number == 5 })?.string {
            composition = text
            segments = [(text, text, [])]
            show(&out, words: false)
            segments = []
            list(&out, (suggestions[text] ?? []).map { ($0.value, $0.key) }, category: 2)
        } else if key?.first(where: { $0.number == 3 })?.varint == Mozc.SpecialKey.space.rawValue, let text = composition {
            segments = (clauses[text] ?? [(text, whole[text] ?? [text])]).map { ($0.key, $0.words[0], $0.words) }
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

    private func show(_ out: inout Protobuf.Writer, words: Bool = true) {
        out.message(preeditField) { preedit in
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
        if words, let first = segments.first { list(&out, first.words.map { ($0, "") }, category: 0) }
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

/// macOS's engine as the Google converter's fallback: candidates and learning it was handed.
@MainActor
final class RecordingConverter: JapaneseConverter {
    private(set) var learned: [String] = []
    func candidates(for kana: String) -> [ConversionCandidate] { [ConversionCandidate(text: "macOS " + kana, kanaCount: kana.count)] }
    func moreCandidates(for kana: String) -> [ConversionCandidate] { [ConversionCandidate(text: "more " + kana, kanaCount: kana.count)] }
    func learn(_ candidate: ConversionCandidate, for kana: String) { learned.append(candidate.text) }
    func save() {}
}

#endif
