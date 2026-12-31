import Foundation
import Testing
@testable import ArasoCore

/// `fixPreviousWord` (#49): the line's first word, in as English on keys that are a Korean word too,
/// becomes that word with the key after the Korean word that follows it.
@MainActor @Suite struct FirstWordTests {
    let dictionary: DictionaryEngine
    let field = FakeTextField()

    init() {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("araso-first-\(UUID().uuidString).json")
        dictionary = DictionaryEngine(base: SplittingEngine(base: sharedEngine, english: sharedEngine.english), storeURL: store)
        field.marksFromCaret = true
        field.insertsFromCaret = true
    }

    func session(on: Bool = true, policies: AppPolicies = AppPolicies()) -> InputSession {
        InputSession(engine: dictionary, policies: policies, fixPreviousWord: on)
    }

    func type(_ keys: String, _ session: InputSession) {
        for ch in keys {
            let handled = ch.isLetter ? session.handle(.letter(ch), client: field) : session.handle(.printable(ch), client: field)
            if !handled { field.insertText(String(ch), replacing: nil) }
        }
    }

    @Test func offByDefault() {
        #expect(!Settings().fixPreviousWord)
        type("so rkqtdmfh wnj ", session(on: false))
        #expect(field.text == "so 값으로 줘 ")
    }

    @Test func theNextKeyFixesIt() {
        let s = session()
        type("so rkqtdmfh ", s)
        #expect(field.text == "so 값으로 ") // not on the Space itself
        type("w", s)
        #expect(field.text == "내 값으로 ㅈ")
        #expect(field.marked == NSRange(location: 6, length: 1))
        type("nj ", s)
        #expect(field.text == "내 값으로 줘 ")
    }

    @Test func aSymbolFixesItToo() {
        type("so rkqtdmfh (", session())
        #expect(field.text == "내 값으로 (")
    }

    @Test(arguments: [("so what now ", "so what now "), ("PR so rkqtdmfh wnj ", "PR so 값으로 줘 "),
                      ("github rkqtdmfh wnj ", "github 값으로 줘 "), ("so, rkqtdmfh wnj ", "so, 값으로 줘 "),
                      ("so zz wnj ", "so ㅋㅋ 줘 ")])
    func theseStay(keys: String, want: String) {
        type(keys, session())
        #expect(field.text == want)
    }

    @Test func onALaterLine() {
        field.text = "ok\n"
        field.cursor = 3
        type("so rkqtdmfh wnj ", session())
        #expect(field.text == "ok\n내 값으로 줘 ")
    }

    /// After a click in the middle of a line nothing is known before the word, but the field says.
    @Test func notAfterTextOnTheLine() {
        field.text = "PR "
        field.cursor = 3
        type("so rkqtdmfh wnj ", session())
        #expect(field.text == "PR so 값으로 줘 ")
    }

    @Test func withTheAppsCapital() {
        let s = session()
        type("so ", s)
        field.text = "So "
        type("rkqtdmfh wnj ", s)
        #expect(field.text == "내 값으로 줘 ")
    }

    @Test func notWhereTheFieldChanged() {
        let s = session()
        type("so rkqtdmfh ", s)
        field.text = "no 값으로 "
        type("wnj ", s)
        #expect(field.text == "no 값으로 줘 ")
    }

    @Test func notWhereTheFieldCantBeRead() {
        field.readable = false
        type("so rkqtdmfh wnj ", session())
        #expect(field.text == "so 값으로 줘 ")
    }

    @Test func aTaughtWordStays() {
        dictionary.add(.init(keys: "so", language: .english, source: .user))
        type("so rkqtdmfh wnj ", session())
        #expect(field.text == "so 값으로 줘 ")
    }

    @Test func aSwitchedWordStays() {
        let s = session()
        type("so ", s)
        #expect(s.handle(.cycle, client: field)) // 내
        while field.text != "so " { #expect(s.handle(.cycle, client: field)) }
        type("rkqtdmfh wnj ", s)
        #expect(field.text == "so 값으로 줘 ")
    }

    /// Picked while still being typed, before its Space: 내, then back to so.
    @Test func aWordPickedWhileTypedStays() {
        let s = session()
        type("so", s)
        #expect(s.handle(.cycle, client: field))
        #expect(field.text == "내")
        while field.text != "so" { #expect(s.handle(.cycle, client: field)) }
        type(" rkqtdmfh wnj ", s)
        #expect(field.text == "so 값으로 줘 ")
    }

    /// Put back to English, a fixed word is learned as a correction, so it isn't fixed again.
    @Test func putBackIsLearned() {
        let s = session()
        type("so rkqtdmfh wnj ", s)
        #expect(field.text == "내 값으로 줘 ")
        field.cursor = 1
        #expect(s.handle(.cycle, client: field))
        while !field.text.hasPrefix("so") { #expect(s.handle(.cycle, client: field)) }
        #expect(s.handle(.enter, client: field))
        #expect(field.text == "so 값으로 줘 ")
        #expect(dictionary.correctedOnce("so", app: nil) == .english)

        field.text = ""
        field.cursor = 0
        type("so rkqtdmfh wnj ", session())
        #expect(field.text == "so 값으로 줘 ")
    }

    @Test func notInAStrictApp() {
        type("so rkqtdmfh wnj ", session(policies: AppPolicies(overrides: ["*": .init(conversionThreshold: 0.97)])))
        #expect(!field.text.hasPrefix("내"))
    }

    /// The next word's own switch key still finds it where it is after the words before it moved.
    @Test func theWordsAfterItCanStillBeSwitched() {
        let s = session()
        type("so rkqtdmfh wnj ", s)
        #expect(s.handle(.cycle, client: field))
        #expect(field.text.hasPrefix("내 값으로 ") && field.text != "내 값으로 줘 ")
    }
}
