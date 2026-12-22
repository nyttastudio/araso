@testable import ArasoCore
import Foundation
import Testing

/// A field that says neither where the caret nor where the marked text is (Windows' text service
/// sends `[-1, 0]` for one): words go in, and nothing is added to the place it doesn't know.
@MainActor @Suite struct NoPositionsTests {
    final class Field: TextClient {
        var inserted = ""
        var caret = NSRange(location: NSNotFound, length: 0)
        func setMarkedText(_ text: String) {}
        func setMarkedText(_ text: String, replacing range: NSRange) {}
        func insertText(_ text: String, replacing range: NSRange?) { inserted += text }
        func selectedRange() -> NSRange { caret }
        func markedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
        func text(in range: NSRange) -> String? { nil }
    }

    let field = Field()
    let session: InputSession = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-nopos-\(UUID().uuidString).json")
        return InputSession(engine: DictionaryEngine(base: SplittingEngine(base: trilingual, english: trilingual.english,
                                                                           japanese: trilingual.segmenter), storeURL: url))
    }()

    func type(_ s: String) {
        for ch in s where !session.handle(ch.isLetter ? .letter(ch) : .printable(ch), client: field) {
            field.inserted.append(ch) // the app types the key passed on
        }
    }

    @Test func wordsKeepGoingIn() {
        type("hello world dkssud hello ")
        #expect(field.inserted == "hello world 안녕 hello ")
        #expect(session.recent.isEmpty) // nothing to come back to
    }

    @Test func switchKeysAndArrowsAfterAWordChangeNothing() {
        for key in [InputSession.Key.cycle, .guess, .left, .right, .shiftLeft, .delete, .down] {
            type("dkssud ")
            let before = field.inserted
            _ = session.handle(key, client: field)
            session.caretMoved(client: field)
            #expect(field.inserted == before)
        }
    }

    /// The field starts to say where the caret is after the word went in.
    @Test func aCaretKnownOnlyLater() {
        type("dkssud ")
        field.caret = NSRange(location: 3, length: 0)
        _ = session.handle(.cycle, client: field)
        type("hello world ")
        #expect(field.inserted == "안녕 hello world ")
    }
}
