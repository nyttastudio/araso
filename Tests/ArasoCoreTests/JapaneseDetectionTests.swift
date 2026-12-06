import Testing
@testable import ArasoCore

let trilingual = HeuristicEngine(english: sharedEngine.english, korean: sharedEngine.korean, japanese: JapaneseModel.shared)

@Suite struct JapaneseDetectionTests {
    @Test func modelLoads() {
        #expect(JapaneseModel.shared != nil)
    }

    @Test(arguments: [
        ("konnnichiha", "こんにちは"), ("watashihagakuseidesu", "わたしはがくせいです"), ("arigatougozaimasu", "ありがとうございます"),
        ("kyouhaiitenkidesune", "きょうはいいてんきですね"), ("ra-mentabetai", "らーめんたべたい"), ("sumimasen", "すみません"),
        ("yoroshikuonegaishimasu", "よろしくおねがいします"), ("daijoubu", "だいじょうぶ"),
    ])
    func japanesePhrases(keys: String, kana: String) {
        let d = trilingual.decide(keys, context: DecisionContext())
        #expect(d.language == .japanese, "\(keys): \(d.explanation)")
        #expect(d.output == kana)
    }

    @Test(arguments: ["hello", "world", "keyboard", "wanna", "gotta", "the", "people", "thanks", "commit", "same"])
    func englishStaysEnglish(word: String) {
        let d = trilingual.decide(word, context: DecisionContext())
        #expect(d.language == .english, "\(word): \(d.explanation)")
    }

    @Test(arguments: [("dkssudgktpdy", "안녕하세요"), ("gksrmf", "한글"), ("rkatkgkqslek", "감사합니다"), ("tkfkd", "사랑")])
    func koreanStaysKorean(keys: String, hangul: String) {
        let d = trilingual.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys): \(d.explanation)")
        #expect(d.output == hangul)
    }

    /// After English, keys the English list doesn't know that read as clean kana, four or more,
    /// are a Japanese phrase: the previous word pulls at them as little as at 내가 after English.
    @Test(arguments: [("inumanisentaku", "いぬまにせんたく"), ("haitatsuba", "はいたつば"), ("tahidari", "たひだり"), ("hashinde", "はしんで")])
    func japanesePhraseAfterEnglish(keys: String, kana: String) {
        let d = trilingual.decide(keys, context: DecisionContext(previousLanguage: .english))
        #expect(d.language == .japanese && d.output == kana, "\(keys): \(d.output) \(d.explanation)")
    }

    /// Shorter clean kana after English (tai, shi, karan) are names and abbreviations more often
    /// than Japanese, and a known English word (same, kite) is English there whatever its kana.
    @Test(arguments: ["tai", "shi", "karan", "same", "kite", "hello", "machine"])
    func shortOrKnownWordAfterEnglishStaysEnglish(word: String) {
        let d = trilingual.decide(word, context: DecisionContext(previousLanguage: .english))
        #expect(d.language == .english, "\(word): \(d.output) \(d.explanation)")
    }

    @Test func japaneseContextHelpsAmbiguousWords() {
        // "kami" (紙/髪/神) after Japanese reads as Japanese.
        #expect(trilingual.decide("kamiwo", context: DecisionContext(previousLanguage: .japanese)).language == .japanese)
    }

    @Test func japaneseWordListLoads() {
        #expect(JapaneseModel.shared?.isKnownWord("それ") == true)
        #expect(JapaneseModel.shared?.isCommonWord("それ") == true)
        #expect(JapaneseModel.shared?.isKnownWord("もの") == true)
        #expect(JapaneseModel.shared?.isKnownWord("どん") == true)
        #expect(JapaneseModel.shared?.isCommonWord("どん") == false)
    }

    /// Frequent Japanese words whose romaji is also an English word (それ, もの, ため, もっと,
    /// おれ, なん, たら, いけ, まえ, ほん) stay Japanese after Japanese, while remaining English
    /// standalone and after English.
    @Test(arguments: [
        ("sore", "それ"), ("mono", "もの"), ("tame", "ため"), ("motto", "もっと"),
        ("ore", "おれ"), ("nan", "なん"), ("tara", "たら"), ("ike", "いけ"),
        ("mae", "まえ"), ("hon", "ほん"),
    ])
    func japaneseOverlapWordsAfterJapanese(keys: String, kana: String) {
        let afterJa = trilingual.decide(keys, context: DecisionContext(previousLanguage: .japanese))
        #expect(afterJa.language == .japanese && afterJa.output == kana, "\(keys) after ja: \(afterJa.output) \(afterJa.explanation)")

        let standalone = trilingual.decide(keys, context: DecisionContext())
        #expect(standalone.language == .english, "\(keys) standalone: \(standalone.output) \(standalone.explanation)")

        let afterEn = trilingual.decide(keys, context: DecisionContext(previousLanguage: .english))
        #expect(afterEn.language == .english, "\(keys) after en: \(afterEn.output) \(afterEn.explanation)")
    }

    /// Words ending in `n` (`hon`, `nan`, `san`, `shin`) leave `n` pending while typing; the
    /// preview (`partial: true`) must still match the committed `.japanese` decision.
    @Test(arguments: ["hon", "nan", "san", "shin"])
    func trailingNJapaneseOverlapMatchesInPartialPreview(keys: String) {
        let preview = trilingual.decide(keys, context: DecisionContext(previousLanguage: .japanese, partial: true))
        let commit = trilingual.decide(keys, context: DecisionContext(previousLanguage: .japanese, partial: false))
        #expect(preview.language == .japanese, "\(keys) preview: \(preview.output) \(preview.explanation)")
        #expect(commit.language == .japanese, "\(keys) commit: \(commit.output) \(commit.explanation)")
    }

    /// Core SCOWL 10 English words and everyday SCOWL 20–35 words whose kana match only rare
    /// Japanese words stay English even right after Japanese.
    @Test(arguments: ["you", "made", "same", "make", "take", "home", "name", "don", "mate", "nose", "shine", "opera"])
    func commonEnglishWordsStayEnglishAfterJapanese(word: String) {
        let d = trilingual.decide(word, context: DecisionContext(previousLanguage: .japanese))
        #expect(d.language == .english, "\(word) after ja: \(d.output) \(d.explanation)")
    }

    @Test func escCycleIncludesJapaneseOnlyWhenEnabled() {
        #expect(Language.korean.next(for: "sushi", japanese: true) == .japanese)
        #expect(Language.korean.next(for: "sushi", japanese: false) == .english)
        #expect(Language.japanese.next(for: "sushi", japanese: true) == .english)
        // No Korean reading for "ra-men".
        #expect(Language.english.next(for: "ra-men", japanese: true) == .japanese)
    }

    @Test func japaneseOffByDefault() {
        #expect(sharedEngine.decide("konnnichiha", context: DecisionContext()).language != .japanese)
    }

    @Test(arguments: [("tereba", "てれば"), ("ninete", "にねて"), ("desoko", "でそこ"), ("tosuru", "とする"), ("takoto", "たこと")])
    func threeKanaClausesSwitchAfterEnglish(keys: String, kana: String) {
        let d = trilingual.decide(keys, context: DecisionContext(previousLanguage: .english))
        #expect(d.language == .japanese && d.output == kana, "\(keys) → \(d.output) \(d.explanation)")
    }

    @Test(arguments: ["mitsuko", "takeda", "mizuki", "nsa", "iii", "hiragana", "katakana"])
    func romanizedNamesInvalidInitialNAndScriptNamesStayEnglishAfterEnglish(keys: String) {
        let d = trilingual.decide(keys, context: DecisionContext(previousLanguage: .english))
        #expect(d.language == .english, "\(keys) → \(d.output) \(d.explanation)")
    }
}
