import Foundation
import Testing
@testable import ArasoCore

/// Korean on or off, in the settings (`Settings.korean`) and per app (`AppPolicy.korean`).
@MainActor @Suite struct KoreanOffTests {
    func engine() -> DictionaryEngine {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("araso-kooff-\(UUID().uuidString).json")
        return DictionaryEngine(base: SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter),
                                english: trilingual.english, korean: trilingual.korean, japaneseParticles: true, storeURL: store)
    }

    func session(korean: Bool = false, japanese: Bool = true, apps: [String: AppPolicy.Override] = [:],
                 engine: DictionaryEngine? = nil, fixSlips: Bool = false, converter: JapaneseConverter? = nil) -> InputSession {
        InputSession(engine: engine ?? self.engine(), policies: AppPolicies(overrides: apps), converter: converter,
                     japaneseEnabled: japanese, fixSlips: fixSlips, koreanEnabled: korean)
    }

    @discardableResult
    func typed(_ s: String, in session: InputSession, _ field: FakeTextField = FakeTextField()) -> String {
        for ch in s {
            let handled = ch.isLetter ? session.handle(.letter(ch), client: field) : session.handle(.printable(ch), client: field)
            if !handled { field.insertText(String(ch), replacing: nil) }
        }
        return field.text
    }

    func hasHangul(_ text: String) -> Bool { text.contains(where: InputSession.isHangul) }

    @Test func settingIsOnUnlessTurnedOff() throws {
        #expect(Settings().korean)
        #expect(try JSONDecoder().decode(Settings.self, from: Data(#"{ "japanese": true }"#.utf8)).korean)
        let off = try JSONDecoder().decode(Settings.self, from: Data(#"{ "korean": false }"#.utf8))
        #expect(!off.korean)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(off)) == off)
    }

    @Test func entryReadsAndWritesKorean() throws {
        let entry = try JSONDecoder().decode(AppPolicy.Override.self, from: Data(#"{ "korean": false }"#.utf8))
        #expect(entry.korean == false)
        #expect(try JSONDecoder().decode(AppPolicy.Override.self, from: JSONEncoder().encode(entry)) == entry)
        var policies = AppPolicies(overrides: ["x": entry, AppPolicies.defaultKey: AppPolicy.Override(korean: false)])
        #expect(!policies.policy(for: "x").korean(default: true))
        // The default's Korean is the Languages tab's.
        #expect(policies.policy(for: "y").korean(default: true))
        #expect(!policies.koreanUsed(default: false))
        policies.set(AppPolicy(korean: true), for: "z")
        #expect(policies.overrides["z"]?.korean == true)
        #expect(policies.koreanUsed(default: false))
    }

    /// Korean words, particles, a letter + particle, English + Korean, a word with digits, and
    /// Japanese with Korean after it: no Hangul while typing, at Space or through the switch key.
    @Test(arguments: ["dkssud", "gksrmf", "githubdp", "xdp", "hellodnjfem", "mp3fmf", "dhqtus1", "rirekifmf", "kyouhaehtlfkr", "dhsmfdmsgoogle", "rr"],
          [true, false])
    func nothingReadsAsKorean(_ keys: String, japanese: Bool) {
        let s = session(japanese: japanese), field = FakeTextField()
        for ch in keys {
            typed(String(ch), in: s, field)
            #expect(!hasHangul(field.text), "\(field.text)")
        }
        for _ in 0..<4 {
            _ = s.handle(.cycle, client: field)
            #expect(!hasHangul(field.text), "\(field.text)")
            #expect(s.readings?.languages.contains { $0 == .korean || $0 == .mixed } != true)
        }
        // A session of its own: the one above still has the word, in the reading the switch key gave it.
        let ended = session(japanese: japanese), again = FakeTextField()
        typed(keys + " ", in: ended, again)
        #expect(!hasHangul(again.text), "\(again.text)")
        for _ in 0..<4 {
            _ = ended.handle(.cycle, client: again)
            #expect(!hasHangul(again.text), "\(again.text)")
        }
    }

    @Test func englishAndJapaneseGoOn() {
        let s = session()
        #expect(typed("hello ", in: s) == "hello ")
        #expect(typed("githubde ", in: s) == "githubで ")
        #expect(typed("kyouha", in: s) == "きょうは")
    }

    /// Kanji conversion, then the switch key and Esc: kana, letters and kanji only.
    @Test(arguments: [InputSession.Key.cycle, .escape])
    func conversionOffersNoKorean(_ key: InputSession.Key) {
        let s = session(converter: FakeConverter()), field = FakeTextField()
        typed("kyouha ", in: s, field)
        #expect(s.conversion != nil)
        for _ in 0..<5 {
            _ = s.handle(key, client: field)
            #expect(!hasHangul(field.text), "\(field.text)")
            #expect(s.readings?.languages.contains { $0 == .korean || $0 == .mixed } != true)
        }
    }

    /// With Japanese off too, only English is left.
    @Test func englishOnly() {
        #expect(typed("dkssud kyouha hello ", in: session(japanese: false)) == "dkssud kyouha hello ")
    }

    @Test func appTurnsKoreanOffAndOn() {
        let off = session(korean: true, apps: ["code": AppPolicy.Override(korean: false)])
        off.activate(app: "code")
        #expect(typed("dkssud ", in: off) == "dkssud ")
        off.activate(app: "notes")
        #expect(typed("dkssud ", in: off) == "안녕 ")
        let on = session(korean: false, apps: ["talk": AppPolicy.Override(korean: true)])
        on.activate(app: "talk")
        #expect(typed("dkssud ", in: on) == "안녕 ")
    }

    /// A word remembered as Korean, alone or with a particle, is decided without that, and stays
    /// remembered for where Korean is on.
    @Test func rememberedKoreanWaits() {
        let engine = engine()
        engine.add(.init(keys: "chrao", language: .korean, source: .user))
        engine.add(.init(keys: "ghostty", language: .english, source: .user))
        let off = session(engine: engine)
        #expect(!hasHangul(typed("chrao chraofmf ghosttydp ", in: off)))
        #expect(typed("ghosttyde ", in: off) == "ghosttyで ")
        #expect(engine.rememberedLanguage("chrao", app: nil) == .korean)
        #expect(typed("chrao ", in: session(korean: true, engine: engine)) == UserDictionary.reading("chrao", as: .korean) + " ")
    }

    /// With only English left a switch key changes nothing, so it corrects nothing: the word learned
    /// as Korean stays, whether Space or another key comes next.
    @Test(arguments: [" ", "s "])
    func switchWithNothingToChangeTeachesNothing(_ rest: String) {
        let engine = engine()
        for _ in 0..<2 { engine.learn("chrao", as: .korean, engineChoice: .english) }
        #expect(engine.rememberedLanguage("chrao", app: nil) == .korean)
        let s = session(japanese: false, engine: engine), field = FakeTextField()
        typed("chrao", in: s, field)
        #expect(s.handle(.cycle, client: field))
        #expect(s.readings == nil)
        #expect(typed(rest, in: s, field) == "chrao" + rest)
        s.activate(app: nil)
        #expect(engine.rememberedLanguage("chrao", app: nil) == .korean)
    }

    /// Round the readings and back to the first corrects nothing either: a word learned in a language
    /// that is off here stays for where it is on.
    @Test(arguments: [Language.korean, .japanese], [1, 2])
    func backToTheFirstReadingKeepsTheHiddenLanguage(_ hidden: Language, _ times: Int) {
        let engine = engine()
        let keys = hidden == .korean ? "dkssud" : "sushi"
        for _ in 0..<times { engine.learn(keys, as: hidden, engineChoice: .english) }
        #expect(engine.dictionary.entries.contains { $0.keys == keys && $0.language == hidden })
        let s = session(korean: hidden != .korean, japanese: hidden != .japanese, engine: engine), field = FakeTextField()
        typed(keys, in: s, field)
        let first = field.text
        repeat { _ = s.handle(.cycle, client: field) } while field.text != first
        typed(" ", in: s, field)
        s.activate(app: nil)
        #expect(engine.dictionary.entries.contains { $0.keys == keys && $0.language == hidden })
    }

    /// Keys remembered as Korean don't keep a Japanese text replacement shortcut from them.
    @Test func rememberedKoreanLeavesJapaneseShortcuts() {
        let engine = engine()
        engine.add(.init(keys: "go", language: .korean, source: .user))
        let s = session(engine: engine)
        s.replacements = ["ご": ["ございます"]]
        #expect(typed("go", in: s) == "ご")
    }

    /// 3-set's jamo on digits and symbols are just those keys.
    @Test func threeSetKeysAreTheirSymbols() {
        KoreanLayout.$override.withValue(.sebeolsikFinal) {
            let s = session(japanese: false)
            #expect(typed("kf2 ;f3 0000 k8s ", in: s) == "kf2 ;f3 0000 k8s ")
        }
    }

    /// No typo fixes, no guesses, no Hangul shortcut.
    @Test func noGuessesOrShortcuts() {
        let s = session(japanese: false, fixSlips: true), field = FakeTextField()
        s.replacements = ["ㅈㅅ": ["죄송합니다"]]
        #expect(typed("clekrk wt ", in: s, field) == "clekrk wt ")
        #expect(!s.canGuess)
        typed("dkssud", in: s, field)
        #expect(s.handle(.guess, client: field))
        #expect(s.guesses == nil)
        #expect(!hasHangul(field.text))
    }
}
