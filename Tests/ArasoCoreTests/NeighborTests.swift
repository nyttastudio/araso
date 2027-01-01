import Foundation
import Testing
@testable import ArasoCore

/// Words the text around them decides: the rest of a word typed right after Hangul (#108), a line's
/// first word with a Korean word after it (#49, `FirstWordTests`), numbers with Korean units (#119). What doesn't come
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

    @Test(arguments: [("so rkqtdmfh wnj", "so 값으로 줘"), ("Eh qkRna wnj", "또 바꿈 줘"), ("so what", "so what"), ("PR so rkqtdmfh", "PR so 값으로")])
    func theLinesFirstWord(keys: String, want: String) {
        #expect(typed(keys) == want)
    }

    /// The letters after a number count it from the first on, not only inside the word (#119).
    @Test(arguments: [("30qns-1tlrks", "30분-1시간"), ("2qkr3dlf", "2박3일"), ("2tl3qns", "2시3분"), ("3tl30qnsdp", "3시30분에"),
                      ("1dnjf1dlf-2dnjf3dlf", "1월1일-2월3일"), ("3aks-5aksdnjs", "3만-5만원")])
    func numbersWithKoreanUnits(keys: String, want: String) {
        #expect(typed(keys) == want)
    }

    /// Units whose keys are a syllable too stay English after a number (not 5츠, 16휴), with a
    /// particle too, but not where the keys are a Korean word (5유로: db + 로).
    @Test(arguments: [("5cm", "5cm"), ("1.5cmfmf", "1.5cm를"), ("16gb", "16gb"), ("30fps-60fpsfh", "30fps-60fps로"), ("10th", "10th"),
                      ("5th-gen", "5th-gen"), ("5dbfh", "5유로"), ("5emfja", "5드럼"), ("5theo", "5소대"), ("1whdnjs", "1조원"),
                      ("5ch", "5초"), ("1ro-2ro", "1개-2개"), ("1qns30ch", "1분30초"), ("5CH", "5CH")])
    func unitsAfterNumbers(keys: String, want: String) {
        #expect(typed(keys) == want)
    }

    /// The switch key goes round back to the mixed reading it went in as, committed or still typed.
    @Test(arguments: [("1", "ro-2cm", "1개-2cm"), ("5", "cmfmf", "5cm를"), ("1", "qkr3dlf-abc", "1박3일-abc")], [true, false])
    func switchingComesBack(_ word: (String, String, String), committed: Bool) {
        let (session, field) = start()
        let space = committed ? " " : ""
        type(word.0 + word.1 + space, session, field)
        #expect(field.text == word.2 + space)
        #expect(session.handle(.cycle, client: field))
        #expect(field.text != word.2 + space)
        for _ in 0..<4 where field.text != word.2 + space { #expect(session.handle(.cycle, client: field)) }
        #expect(field.text == word.2 + space)
    }

    /// A clause that starts inside a word goes by the digit before it there, and so does a cut word's rest.
    @Test func aClauseInsideAWordSeesTheDigitBeforeIt() {
        let (session, field) = start()
        type("abc1ro-2cm ", session, field)
        #expect(field.text == "abc1개-2cm ")
        field.cursor = 0
        session.caretMoved(client: field)
        _ = session.handle(.cycle, client: field)
        for _ in 0..<4 where session.fixing?.language != .english { _ = session.handle(.cycle, client: field) }
        for _ in 0..<4 { _ = session.handle(.shiftRight, client: field) }
        #expect(session.fixing?.lead == 4)
        #expect(session.readings?.texts.contains("개-2cm") == true)
        for _ in 0..<4 where field.text != "abc1개-2cm " { _ = session.handle(.cycle, client: field) }
        #expect(field.text == "abc1개-2cm ")
    }

    @Test func aCutWordsRestSeesTheDigitBeforeIt() {
        let (session, field) = start()
        type("abc1ro-2cm ", session, field)
        field.cursor = 0
        session.caretMoved(client: field)
        _ = session.handle(.cycle, client: field)
        for _ in 0..<4 where session.fixing?.language != .english { _ = session.handle(.cycle, client: field) }
        for _ in 0..<6 { _ = session.handle(.left, client: field) }
        #expect(session.fixing?.cut == 4)
        #expect(field.text == "abc1개-2cm ")
        _ = session.handle(.enter, client: field) // the front settles, the rest is the word being fixed
        #expect(field.text == "abc1개-2cm ")
    }

    /// Only after a number: elsewhere the keys read as before.
    @Test func unitsOnlyAfterNumbers() {
        #expect(typed("rkqtdmfh em") == "값으로 드")
    }

    @Test(arguments: ["utf-8", "k8s", "src_dir", "cmd0", "24h-48h", "5kg-10kg"])
    func namesWithDigitsStay(keys: String) {
        #expect(typed(keys) == keys)
    }
}
