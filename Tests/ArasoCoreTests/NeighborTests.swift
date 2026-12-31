import Foundation
import Testing
@testable import ArasoCore

/// Words the text around them decides: the rest of a word typed right after Hangul (#108), a line's
/// first word with a Korean word after it (#49), numbers with Korean units (#119). What doesn't come
/// out right yet is a known issue, which fails once it does: take the mark off then.
/// `tools/eval_neighbors.py` counts the same over the word lists.
@MainActor @Suite struct NeighborTests {
    func start(_ before: String = "") -> (InputSession, FakeTextField) {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("araso-neighbor-\(UUID().uuidString).json")
        let engine = DictionaryEngine(base: SplittingEngine(base: sharedEngine, english: sharedEngine.english), storeURL: store)
        let field = FakeTextField()
        field.text = before
        field.cursor = (before as NSString).length
        return (InputSession(engine: engine), field)
    }

    func type(_ keys: String, _ session: InputSession, _ field: FakeTextField) {
        for ch in keys {
            let handled = ch.isLetter ? session.handle(.letter(ch), client: field) : session.handle(.printable(ch), client: field)
            if !handled { field.insertText(String(ch), replacing: nil) }
        }
    }

    /// What the keys come out as in a field that holds `before`, the caret at its end.
    func typed(_ keys: String, after before: String = "") -> String {
        let (session, field) = start(before)
        type(keys + " ", session, field)
        return String(field.text.dropLast())
    }

    @Test(arguments: [("환", "dudgkqslek", "환영합니다"), ("노", "furgoTdj", "노력했어"), ("자", "dustmfjqrp", "자연스럽게"),
                      ("생각", "go", "생각해"), ("골랐으", "aus", "골랐으면"), ("은", "goddptj", "은행에서"), ("이것", "eh", "이것도"),
                      ("삼성", "github", "삼성github"), ("삼성", "githubdptj", "삼성github에서"),
                      ("", "dudgkqslek", "dud합니다")])
    func afterHangul(before: String, keys: String, want: String) {
        #expect(typed(keys, after: before) == want)
    }

    /// Corrected in place: 환엉합니다, Delete back to 환, then the rest again. With the space gone too.
    @Test func theEndOfAWordTypedAgain() {
        let (session, field) = start()
        type("ghksdjdgkqslek ", session, field)
        #expect(field.text == "환엉합니다 ")
        for _ in 0..<5 where !session.handle(.delete, client: field) {
            field.text.removeLast()
            field.cursor -= 1
        }
        type("dudgkqslek ", session, field)
        #expect(field.text == "환영합니다 ")
    }

    /// Return only confirms the word, so the next keys go on from it.
    @Test func typedOnAfterReturnConfirmed() {
        let (session, field) = start()
        type("ghks", session, field)
        #expect(session.handle(.enter, client: field))
        type("dudgkqslek ", session, field)
        #expect(field.text == "환영합니다 ")
    }

    @Test func aKoreanWordStartsTheLine() {
        withKnownIssue("#49") { #expect(typed("so rkqtdmfh wnj") == "내 값으로 줘") }
    }

    @Test(arguments: [("Eh qkRna wnj", "또 바꿈 줘"), ("so what", "so what"), ("PR so rkqtdmfh", "PR so 값으로")])
    func theLinesFirstWord(keys: String, want: String) {
        #expect(typed(keys) == want)
    }

    @Test(arguments: [("30qns-1tlrks", "30분-1시간"), ("2qkr3dlf", "2박3일"), ("2tl3qns", "2시3분")])
    func numbersWithKoreanUnits(keys: String, want: String) {
        withKnownIssue("#119") { #expect(typed(keys) == want) }
    }

    @Test(arguments: ["utf-8", "k8s", "src_dir", "cmd0", "24h-48h", "5kg-10kg"])
    func namesWithDigitsStay(keys: String) {
        #expect(typed(keys) == keys)
    }
}
