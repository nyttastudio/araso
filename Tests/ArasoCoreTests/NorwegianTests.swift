import Foundation
import Testing
@testable import ArasoCore

/// Norwegian in `latinLanguages`: the Latin side is English + Norwegian (bokmål), with æ ø å typed
/// on the Norsk layout (QWERTY's letters, ø æ å on the ; ' [ keys). Korean 2-set stays on its
/// keys, and so does Japanese: a Latin word + Japanese particle still splits, since segmentation
/// knows English only. Off (the default), the English model is the one it always was.
@MainActor @Suite struct NorwegianTests {
    /// Norwegian on, Japanese off.
    let norwegian = HeuristicEngine(english: .norwegianModel)
    /// Norwegian and Japanese on.
    let both = HeuristicEngine(english: .norwegianModel, korean: sharedEngine.korean, japanese: JapaneseModel.shared)
    let field = FakeTextField()

    func type(_ session: InputSession, _ s: String) {
        for ch in s {
            let handled = ch.isLetter ? session.handle(.letter(ch), client: field) : session.handle(.printable(ch), client: field)
            if !handled { field.insertText(String(ch), replacing: nil) }
        }
    }

    /// A session as the input method builds one with Norwegian on (and Japanese, when asked).
    func session(japanese: Bool = false) -> InputSession {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-norwegian-\(UUID().uuidString).json")
        let engine = japanese ? both : norwegian
        let splitting = SplittingEngine(base: engine, english: engine.english, japanese: japanese ? engine.segmenter : nil)
        return InputSession(engine: DictionaryEngine(base: splitting, english: engine.english, storeURL: url),
                            policies: .escSwitches, japaneseEnabled: japanese)
    }

    // MARK: - The Norsk layout

    @Test func norskLayoutPutsLettersOnTheSymbolKeys() {
        let n = LatinLayout.norwegian
        #expect(n.character(onSeat: ";") == "ø")
        #expect(n.character(onSeat: "'") == "æ")
        #expect(n.character(onSeat: "[") == "å")
        #expect(n.character(onSeat: ":") == "Ø")
        #expect(n.character(onSeat: "e") == "e")
        #expect(n.seat(of: "ø") == ";")
        #expect(n.seat(of: "Å") == "{")
        #expect(n.character(keyCode: 41, shift: false, capsLock: false) == "ø") // the ; key
        #expect(n.character(keyCode: 39, shift: true, capsLock: false) == "Æ")  // the ' key
        #expect(n.character(keyCode: 33, shift: false, capsLock: true) == "Å")  // the [ key
        #expect(n.isLetterSeat("ø") && n.isLetterSeat("å") && n.isLetterSeat("æ"))
        for seat in "qwertyuiop[asdfghjkl;'zxcvbnmQWERTYUIOP{ASDFGHJKL:\"ZXCVBNM" {
            #expect(n.seat(of: n.character(onSeat: seat)) == seat)
        }
        #expect(!LatinLayout.romajiChoices.contains(.norwegian))
        #expect(LatinLayout.romajiChoices.contains(.qwerty) && LatinLayout.romajiChoices.contains(.colemak))
    }

    /// The symbols QWERTY has on the ø æ å keys are typed with ⌥ on the same key (`InputController`),
    /// so https:// and don't can still be typed; on the other layouts ⌥ on a key stays the app's.
    @Test func optionOnALetterKeyTypesTheSymbolItDisplaced() {
        let n = LatinLayout.norwegian
        #expect(n.displacedSymbol(keyCode: 41, shift: false) == ";")
        #expect(n.displacedSymbol(keyCode: 41, shift: true) == ":")
        #expect(n.displacedSymbol(keyCode: 39, shift: false) == "'")
        #expect(n.displacedSymbol(keyCode: 39, shift: true) == "\"")
        #expect(n.displacedSymbol(keyCode: 33, shift: false) == "[")
        #expect(n.displacedSymbol(keyCode: 33, shift: true) == "{")
        #expect(n.displacedSymbol(keyCode: 0, shift: false) == nil)   // the a key types a letter everywhere
        #expect(n.displacedSymbol(keyCode: 49, shift: false) == nil)  // Space
        for layout in [LatinLayout.qwerty, .colemak, .colemakDH] {
            #expect(layout.displacedSymbol(keyCode: 41, shift: false) == nil)
            #expect(layout.displacedSymbol(keyCode: 39, shift: false) == nil)
        }
    }

    /// The other layouts type the two keys the Norsk one adds as themselves.
    @Test func otherLayoutsKeepTheSymbolKeys() {
        for layout in [LatinLayout.qwerty, .colemak, .colemakDH] {
            #expect(layout.character(onSeat: "'") == "'")
            #expect(layout.character(onSeat: "[") == "[")
            #expect(layout.character(keyCode: 39, shift: true, capsLock: false) == "\"")
            #expect(layout.character(keyCode: 33, shift: false, capsLock: false) == "[")
            #expect(!layout.isLetterSeat("'") && !layout.isLetterSeat("["))
        }
        #expect(LatinLayout.qwerty.character(keyCode: 41, shift: false, capsLock: false) == ";")
        #expect(LatinLayout.colemak.character(onSeat: "P") == ":")
    }

    // MARK: - The Norwegian model

    @Test(arguments: [
        "jeg", "ikke", "takk", "hyggelig", "selvfølgelig", "kjøpe", "blå", "øl", "på", "så", "fordi", "gjerne",
        "norsk", "leilighet", "bilder", "fotograf", "visning", "eiendom", "sjø", "fjord", "været",
        "hello", "github", "the", "please",
    ])
    func norwegianAndEnglishWordsStayLatin(word: String) {
        LatinLayout.$override.withValue(.norwegian) {
            for previous in [nil, Language.english, .korean] {
                let d = norwegian.decide(word, context: DecisionContext(previousLanguage: previous))
                #expect(d.language == .english, "\(word) after \(String(describing: previous)) → \(d.output) \(d.explanation)")
                #expect(d.output == word)
            }
        }
    }

    @Test(arguments: [("dkssudgktpdy", "안녕하세요"), ("rkatkgkqslek", "감사합니다"), ("dhsmf", "오늘"), ("tkfkd", "사랑"),
                      ("nn", "ㅜㅜ"), ("rt", "ㄱㅅ")])
    func koreanStaysOnItsKeys(keys: String, text: String) {
        LatinLayout.$override.withValue(.norwegian) {
            let d = norwegian.decide(keys, context: DecisionContext())
            #expect(d.language == .korean && d.output == text, "\(keys) → \(d.output) \(d.explanation)")
        }
    }

    /// Through a session, as typed: Korean, Norwegian with æ ø å, English and chat jamo in one line.
    /// The ; ' [ keys arrive as the letters ø æ å, as `InputController` sends them.
    @Test func typesKoreanNorwegianEnglishAndChatJamo() {
        EnglishModel.$override.withValue(.norwegianModel) {
            LatinLayout.$override.withValue(.norwegian) {
                type(session(), "dkssud jeg kjøpte en blå bil hello ")
                #expect(field.text == "안녕 jeg kjøpte en blå bil hello ")
                let chat = FakeTextField()
                let chatSession = session()
                for ch in "nn rt " where !(ch.isLetter ? chatSession.handle(.letter(ch), client: chat)
                                                     : chatSession.handle(.printable(ch), client: chat)) {
                    chat.insertText(String(ch), replacing: nil)
                }
                #expect(chat.text == "ㅜㅜ ㄱㅅ ")
            }
        }
    }

    /// A word with æ, ø or å can't be Korean at all: those keys have no jamo.
    @Test func extraLettersNeverReadAsKorean() {
        LatinLayout.$override.withValue(.norwegian) {
            #expect(HangulComposer.compose(keys: "blå") == nil)
            #expect(HangulComposer.compose(keys: "kjøpe") == nil)
            #expect(Language.korean.next(for: "blå") == .english)
            #expect(norwegian.english.isKnownWord("kjøpe"))
            #expect(norwegian.english.isKnownWord("kjøpte")) // kjøp + te through the Norwegian stem
            #expect(norwegian.english.isKnownWord("bilen"))  // bil + en
            #expect(norwegian.english.averageLogProbability("kjøpe") > -3)
            #expect(norwegian.english.averageLogProbability("blåbær") > norwegian.english.averageLogProbability("xqzkv"))
        }
    }

    /// A Norwegian word with a Korean particle after it splits like an English one: kjøp에.
    @Test func norwegianWordPlusKoreanParticle() {
        LatinLayout.$override.withValue(.norwegian) {
            let engine = SplittingEngine(base: norwegian, english: norwegian.english)
            let d = engine.decide("kjøpdp", context: DecisionContext())
            #expect(d.language == .mixed && d.output == "kjøp에", "\(d.output) \(d.explanation)")
        }
    }

    /// The English n-grams are untouched: a stranger to both lists scores as it does in the English
    /// model, and only a listed Norwegian word (or one with æ ø å) gets the Norwegian n-grams' score.
    @Test(arguments: ["nn", "rt", "kitte", "ufos", "googlede", "sushide", "xqzkv"])
    func unlistedWordsScoreAsEnglish(word: String) {
        #expect(EnglishModel.norwegianModel.averageLogProbability(word) == EnglishModel.english.averageLogProbability(word))
        #expect(EnglishModel.norwegianModel.isKnownWord(word) == EnglishModel.english.isKnownWord(word))
    }

    // MARK: - With Japanese on too

    /// Segmentation inside a romaji phrase knows English only (`EnglishModel.base`): de is a
    /// Norwegian word, and googlede is still google + で.
    @Test func japanesePhrasesSplitAsWithoutNorwegian() {
        let d = both.decide("kyouhagoogledekensaku", context: DecisionContext())
        #expect(d.language == .japanese)
        #expect(d.output == "きょうはgoogleでけんさく")
        #expect(EnglishModel.norwegianModel.base === EnglishModel.english)
        #expect(EnglishModel.english.base === EnglishModel.english)
        #expect(both.segmenter?.english === EnglishModel.english)
    }

    @Test(arguments: [("kitte", "きって"), ("kitto", "きっと"), ("densha", "でんしゃ")])
    func romajiStaysJapanese(keys: String, kana: String) {
        let d = both.decide(keys, context: DecisionContext())
        #expect(d.language == .japanese && d.output == kana, "\(keys) → \(d.output) \(d.explanation)")
    }

    /// Latin word + Japanese particle, and the chat jamo, as without Norwegian.
    @Test(arguments: [("googlede", "googleで"), ("loginde", "loginで"), ("homede", "homeで"), ("bugga", "bugが"),
                      ("nn", "ㅜㅜ"), ("rt", "ㄱㅅ")])
    func sessionWithJapaneseTypesAsWithoutNorwegian(keys: String, expected: String) {
        EnglishModel.$override.withValue(.norwegianModel) {
            type(session(japanese: true), keys + " ")
            #expect(field.text == expected + " ")
        }
    }

    /// The decision for a listed Norwegian word that is also clean romaji: it is Norwegian, typed
    /// as a whole (redde, not れっで; matte, not まって). The switch key still reaches the kana.
    @Test(arguments: ["redde", "matte", "sitte"])
    func listedNorwegianWordStaysLatinWithJapaneseOn(word: String) {
        let d = both.decide(word, context: DecisionContext())
        #expect(d.language == .english && d.output == word, "\(word) → \(d.output) \(d.explanation)")
        #expect(Language.english.next(for: word, japanese: true) != .english)
    }

    // MARK: - Off, and the setting

    /// Off (the default), the English model is the one it always was, æ ø å included.
    @Test func offLeavesEnglishAlone() {
        #expect(Settings().latinLanguages == [.english])
        #expect(!Settings().norwegian)
        #expect(EnglishModel.languages == [.english])
        #expect(EnglishModel.shared === EnglishModel.english)
        #expect(!EnglishModel.english.norwegian && EnglishModel.norwegianModel.norwegian)
        #expect(!EnglishModel.english.isKnownWord("kjøpe"))
        #expect(!EnglishModel.english.isKnownWord("ikke"))
        #expect(!EnglishModel.english.isLetter("ø") && EnglishModel.norwegianModel.isLetter("ø"))
        #expect(!EnglishModel.isLatinLetter("ø") && EnglishModel.isLatinLetter("o"))
        #expect(EnglishModel.english.wordCount < EnglishModel.norwegianModel.wordCount)
        EnglishModel.$override.withValue(.norwegianModel) {
            #expect(EnglishModel.shared === EnglishModel.norwegianModel)
            #expect(EnglishModel.isLatinLetter("ø"))
        }
    }

    @Test func settingSavesAndReadsBack() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-norwegian-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Settings(latinLayout: .norwegian, latinLanguages: [.english, .norwegian]).save(to: url)
        let loaded = Settings.load(from: url)
        #expect(loaded.norwegian && loaded.latinLanguages == [.english, .norwegian] && loaded.latinLayout == .norwegian)
        try Settings(latinLanguages: [.english]).save(to: url)
        #expect(!Settings.load(from: url).norwegian)
    }

    /// English is always in the list, a name this version doesn't know is dropped, and the order
    /// given is kept.
    @Test func settingKeepsEnglishAndDropsStrangers() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-norwegian-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{ "latinLanguages": ["norwegian"] }"#.utf8).write(to: url)
        #expect(Settings.load(from: url).latinLanguages == [.english, .norwegian])
        try Data(#"{ "latinLanguages": ["klingon", "english"] }"#.utf8).write(to: url)
        #expect(Settings.load(from: url).latinLanguages == [.english])
        try Data(#"{ "latinLanguages": "norwegian" }"#.utf8).write(to: url)
        #expect(Settings.load(from: url).latinLanguages == [.english])
        #expect(Settings(latinLanguages: [.norwegian]).latinLanguages == [.english, .norwegian])
        #expect(LatinLanguage.list(from: nil) == [.english])
    }
}
