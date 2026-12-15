import Foundation

/// An English word with a particle typed straight after it (`githubdp` → `github에`,
/// `githubde` → `githubで`) is one more reading of the keys, scored like the whole-token
/// readings it competes with: average log-probability per keystroke.
///
/// - The front scores as English: a known word gets the dictionary floors `HeuristicEngine`
///   uses, capitals typed on purpose (API, GitHub) a higher one, anything else its spelling.
/// - The particle scores by how common it is, and switching language costs a little.
/// - The whole token scores as Korean (a Korean word, or one with a particle, gets a floor),
///   as unknown English, and with Japanese on as kana.
///
/// The split wins only by `margin`. `form에서` splits because 래그 is no Korean word and form
/// is everyday English; `핸들을` doesn't, because 핸들 is a word.
public struct ParticleSplitter: Sendable {
    public let english: EnglishModel
    public let korean: KoreanModel
    public let japanese: JapaneseModel?
    public var weights: Weights

    /// Log-probabilities for a whole word or particle, not per key, so a longer front or
    /// particle isn't favored for its length.
    public struct Weights: Sendable {
        /// A known English word: `knownBase` minus `perLevel` per SCOWL level (10 = everyday).
        public var knownBase = -4.0
        public var perLevel = 0.15
        /// An acronym (API, UI, PR) or a name with a capital inside (GitHub, VSCode, macOS).
        public var acronym = -6.0
        public var name = -7.0
        /// Taken off once from the spelling score of a front (or token) that isn't a known word.
        public var unknownWord = 3.0
        /// Taken off once more when the front isn't a known word: an unknown word with a
        /// particle after it is rarer than an unknown word (names: adriano, porto, chandi).
        public var unknownFront = 3.0
        /// A common particle (에, 를, で…) and the other endings (처럼, 했어, まで…).
        public var coreParticle = -2.5
        public var otherParticle = -4.5
        /// Once per split, for switching language inside a token.
        public var switchCost = 1.0
        /// Instead of `switchCost` for an ordinary English word and a Korean word (hello월드): rarer
        /// than a particle or an acronym or name with a word after it (github에, PC카톡).
        public var wordSwitchCost = 9.0
        /// Added to a particle of a pair (은/는, 을/를) after an acronym when it is the form the
        /// acronym's last letter takes (TM은, TV는): after another word either form may follow,
        /// after an acronym only that one does, so twice as likely (ln 2).
        public var agreement = 0.7
        /// Per key, the least a Korean word (or a word with a particle) scores.
        public var koreanWordFloor = -1.4
        /// Taken off once from a broken Hangul reading (stray jamo mixed with syllables: ㄴ노로,
        /// ㅋ노의, ㅡㄴ입니다), so lowercase abbreviations + particles (ssh로, zsh의, ms입니다) clear
        /// `margin` over garbled Hangul while Korean typos (ㅂ책은) still stay Korean.
        public var brokenKorean = 2.0
        /// Added per key to the kana reading's score, as `HeuristicEngine.japaneseOffset`.
        public var japaneseOffset = 1.4
        /// How far (per key) the split has to lead the best whole-token reading.
        public var margin = 0.3
        /// How far a piece of a word with digits, `-` or `_` in it (`SplittingEngine.decideJoined`)
        /// has to lead as Korean over English, over all its keys, and how much more a single
        /// syllable: tuned on identifiers and words before digits made from en_50k, common
        /// abbreviations and ko_50k (src_dir, cmd0, 보고서_최종, 옵션1), as in #39.
        public var identifierCost = 2.5
        public var oneSyllableInIdentifier = 20.0

        public init() {}
    }

    public enum Split: Equatable, Sendable {
        case korean(MixedWord)
        case japanese(english: String, particle: String)

        public var text: String {
            switch self {
            case .korean(let mixed): mixed.text
            case .japanese(let english, let particle): english + particle
            }
        }
    }

    /// Japanese particles that score `coreParticle` (から, まで, より score `otherParticle`).
    static let coreJapanese: Set<String> = ["で", "に", "を", "は", "が", "の", "と", "も"]
    /// Particles that follow a noun most of the time: they score `coreParticle`.
    static let coreKorean: Set<String> = Set("에 에서 에게 을 를 은 는 이 가 도 로 으로 와 과 의 만 까지 부터 랑 이랑 한테 처럼 보다".split(separator: " ").map(String.init))
    /// Core particles whose keys no English name ends in, after which an unknown word written as
    /// a name (Araso, Esc) pays no `unknownFront`. Not 도, 나 and 이 (eh, sk, di: Neleh, Kursk,
    /// Jordi), nor the endings (해 is go: Thiago).
    static let afterNameParticles: Set<String> = coreKorean.subtracting(["도", "나", "이"])
    /// In Korean context, unknown TitleCase names also take 도, 나, 이 and 이나 (`Raycast나`, `Esc도`).
    static let koreanContextNameParticles: Set<String> = coreKorean.union(["나", "이나"])

    public init(english: EnglishModel, korean: KoreanModel = .shared, japanese: JapaneseModel? = nil,
                weights: Weights = Weights()) {
        self.english = english
        self.korean = korean
        self.japanese = japanese
        self.weights = weights
    }

    /// The best split of `keys`, if it beats reading the whole token as one language.
    /// Japanese particles only with `japaneseOn`, Korean particles and words only with `koreanOn`.
    public func split(_ keys: String, japaneseOn: Bool, koreanOn: Bool = true, previousLanguage: Language? = nil) -> Split? {
        scored(keys, japaneseOn: japaneseOn, koreanOn: koreanOn, previousLanguage: previousLanguage)
            .flatMap { $0.lead >= weights.margin ? $0.split : nil }
    }

    /// The best split and how far it leads the best whole-token reading (for tuning).
    public func scored(_ keys: String, japaneseOn: Bool, koreanOn: Bool = true, previousLanguage: Language? = nil) -> (split: Split, lead: Double, detail: String)? {
        let chars = Array(keys)
        let n = chars.count
        guard n >= 3, !english.isKnownWord(keys) else { return nil }
        var best: (split: Split, score: Double)?
        // An acronym before the particle, in capitals Shift held on would explain too (RNA까지 as
        // RNARkwl, 꿈까지): the keys aren't read as Korean throughout.
        var acronymFront = false
        let nameParticles = previousLanguage == .korean ? Self.koreanContextNameParticles : Self.afterNameParticles
        func offer(_ split: Split, front: String, particle: Double, korean: String? = nil) {
            if korean == "야" {
                // `di` (`야`) ends many names (`chandi`, `mardi`, `sandi`, `mehdi`); in Korean `야` only
                // attaches after a vowel sound (`이야` after consonants), so require a vowel-final
                // acronym or everyday vowel-ending word.
                let vowelFront = Self.isAcronym(front)
                    ? MixedWord.finalSound(ofAcronym: front) == .vowel
                    : (english.isCommonWord(front) && front.last.map { "aeiouyw".contains($0.lowercased()) } == true)
                if !vowelFront { return }
            }
            guard let w = frontScore(front, asName: korean.map(nameParticles.contains) ?? false,
                                     forKoreanParticle: korean != nil) else { return }
            var particle = particle
            if let korean, w == weights.acronym,
               MixedWord.particleAgrees(korean, final: MixedWord.finalSound(ofAcronym: front)) == true {
                particle += weights.agreement
            }
            let score = (w + particle - weights.switchCost) / Double(n)
            if best.map({ score > $0.score }) ?? true { best = (split, score) }
        }
        for start in 2..<(koreanOn ? n : 2) {
            let tail = String(chars[start...])
            guard tail.first.map(DubeolsikLayout.startsSyllable) == true,
                  let composed = HangulComposer.compose(keys: tail), composed.strayJamo.isEmpty,
                  MixedWord.suffixes.contains(composed.text) else { continue }
            let front = String(chars[..<start])
            if isHeldShiftAcronym(front, tail: tail, particle: composed.text, keys: keys) { acronymFront = true }
            offer(.korean(MixedWord(english: front, koreanKeys: tail, korean: composed.text)), front: front,
                  particle: Self.coreKorean.contains(composed.text) ? weights.coreParticle : weights.otherParticle,
                  korean: composed.text)
        }
        if japaneseOn, japanese != nil {
            for start in max(2, n - 4)..<n {
                let tail = RomajiComposer.compose(String(chars[start...]))
                guard tail.isClean, JapaneseSegmenter.trailingParticles.contains(tail.text) else { continue }
                offer(.japanese(english: String(chars[..<start]), particle: tail.text), front: String(chars[..<start]),
                      particle: Self.coreJapanese.contains(tail.text) ? weights.coreParticle : weights.otherParticle)
            }
        }
        let wholeRomaji = RomajiComposer.compose(keys)
        let wholeHangul = koreanOn ? HangulComposer.compose(keys: keys) : nil
        var w = -Double.infinity, word: (word: MixedWord, score: Double)?
        if koreanOn {
            (w, word) = englishThenKoreanWord(chars, keys: keys, wholeRomaji: wholeRomaji, wholeHangul: wholeHangul)
        }
        guard best != nil || word != nil else { return nil }
        let k = acronymFront || !koreanOn ? -.infinity : koreanScore(keys, composed: wholeHangul)
        let e = english.averageLogProbability(keys) - weights.unknownWord / Double(n)
        let commonLongEnglishFront: Bool
        if case .japanese(let enFront, _)? = best?.split, enFront.count >= 5, english.isCommonWord(enFront) {
            let frontKana = RomajiComposer.compose(enFront.lowercased())
            commonLongEnglishFront = !frontKana.isClean || japanese?.isKnownWord(frontKana.text) != true
        } else {
            commonLongEnglishFront = false
        }
        let j: Double
        if japaneseOn, !commonLongEnglishFront,
           let rawJa = rawJapaneseScore(keys, composed: wholeRomaji) {
            let heuristicPicksJa = wholeRomaji.isClean
                && (rawJa + 0.5 >= english.averageLogProbability(keys) || keys.first?.isUppercase == true)
            j = rawJa + (heuristicPicksJa ? weights.japaneseOffset : 0.5)
        } else {
            j = -.infinity
        }
        let whole = max(k, e, j)
        // English + Korean word is a split too, and the particle split has to beat it, but not by
        // `margin`, which is for splitting at all (funeral로 over funer + 미로).
        let detail = String(format: "split=%.2f ko=%.2f en=%.2f ja=%.2f en+ko=%.2f", best?.score ?? -.infinity, k, e, j, w)
        if let best, best.score >= w {
            return (best.split, min(best.score - whole, best.score - w + weights.margin), detail)
        }
        guard let word else { return nil }
        return (.korean(word.word), word.score - whole, detail)
    }

    /// The keys as an English front and a Korean word of two syllables or more, per key
    /// (PC카톡에서, not PCzkxhr에서): the front as `frontScore`, the word as the whole token is
    /// scored as Korean. A word that is only a particle is the particle split, and one with a
    /// syllable nobody writes is no word (mac + 뇃에서 doesn't stop macshot에서).
    ///
    /// `best` is the best cut, the reading a particle split has to beat. `split` is the best cut
    /// that may stand as a split itself (`mayStandAsWord`): an acronym or name and a word (PC카톡,
    /// TV광고) switch language at `switchCost`, as a particle does; an ordinary word and a Korean
    /// word (hello월드) are rarer and pay `wordSwitchCost`, so a name that spells like English
    /// stays whole (cartman isn't car스무).
    func englishThenKoreanWord(_ chars: [Character], keys: String? = nil, wholeRomaji: RomajiComposer.Result? = nil,
                               wholeHangul: HangulComposer.Result? = nil) -> (best: Double, split: (word: MixedWord, score: Double)?) {
        let keys = keys ?? String(chars)
        let englishOnlyCapital = DubeolsikLayout.hasEnglishOnlyCapital(keys)
        // Clean romaji (hasansowo, はさんそを) is Japanese, and keys that read as Korean throughout
        // are Korean, unless a capital no lingering Shift explains says otherwise (ThkT is 쐈).
        let romajiClean = (wholeRomaji ?? RomajiComposer.compose(keys)).isClean
        let wholeKorean = wholeHangul.map(readsAsKorean(_:)) ?? readsAsKorean(keys)
        let mayStand = !romajiClean && (englishOnlyCapital || !wholeKorean)
        var best = -Double.infinity
        var split: (word: MixedWord, score: Double)?
        for start in 2..<(chars.count - 1) {
            let front = String(chars[..<start]), back = String(chars[start...])
            guard back.first.map(DubeolsikLayout.startsSyllable) == true,
                  let composed = HangulComposer.compose(keys: back), composed.strayJamo.isEmpty,
                  composed.syllables.count >= 2, !MixedWord.suffixes.contains(composed.text) else { continue }
            let knownKorean = isKoreanWordOrWordWithParticle(composed.text)
            guard knownKorean || readsAsKorean(composed), let (w, capitals) = frontReading(front) else { continue }
            let k = koreanScore(back, composed: composed) * Double(back.count)
            // At the cost the cut would pay standing: Lega + 새를 at `switchCost` barred Legato + 를,
            // a better reading than the cut itself at `wordSwitchCost`.
            let cost = capitals ? weights.switchCost : weights.wordSwitchCost
            let score = (w + k - cost) / Double(chars.count)
            best = max(best, score)
            guard mayStand, !capitals || mayStandAsWord(front, englishOnlyCapital: englishOnlyCapital, knownKorean: knownKorean)
            else { continue }
            if split.map({ score > $0.score }) ?? true {
                split = (MixedWord(english: front, koreanKeys: back, korean: composed.text), score)
            }
        }
        return (best, split)
    }

    /// An acronym people write (`EnglishModel.acronyms`: RNA, GMT, not EKF of 딸한테) before a
    /// Korean particle, where nothing but Shift held on (`DubeolsikLayout.hasHeldOverCapital`)
    /// would make the keys Korean throughout: RNARkwl is RNA까지, not 꿈까지. The acronym has to
    /// be the whole run of capitals (EHSms stays 또는; the particle's own shift keys aside, the R
    /// of 까지), and where it spells Hangul people use (RNA, 꿈), the particle has to be the form
    /// the acronym takes: RNA를, but RNAdmf is 꿈을.
    private func isHeldShiftAcronym(_ front: String, tail: String, particle: String, keys: String) -> Bool {
        guard EnglishModel.acronyms.contains(front), DubeolsikLayout.hasHeldOverCapital(keys),
              tail.allSatisfy({ !$0.isUppercase || DubeolsikLayout.isKoreanShiftKey($0) }) else { return false }
        return !readsAsKorean(front)
            || MixedWord.particleAgrees(particle, final: MixedWord.finalSound(ofAcronym: front)) != false
    }

    /// Whether an acronym or name may be the front of a split, not only compete with one: when
    /// a capital no lingering Shift explains is in the keys, or a known Korean word follows and
    /// its own keys spell a syllable no list or corpus has (EU as ㄸ+ㅕ: 뗘). Korean typed fast
    /// keeps its rare syllables (삐졌어 as QLwuTdj: 삐 is rare, but seen) and 쓰정책 (TMwjdcor)
    /// stays Korean. Only the front is judged: the word after may well hold a rare syllable
    /// (또공룡이 as EHrhdfyddl).
    private func mayStandAsWord(_ front: String, englishOnlyCapital: Bool, knownKorean: Bool) -> Bool {
        englishOnlyCapital || !Self.isAcronym(front) || (knownKorean && !spellsSeenKorean(front))
    }

    /// Whole Hangul of syllables seen in the corpus or a word list, however rarely (삐, not 뗘).
    private func spellsSeenKorean(_ keys: String) -> Bool {
        guard let composed = HangulComposer.compose(keys: keys), composed.strayJamo.isEmpty else { return false }
        return composed.syllables.allSatisfy(korean.knowsSyllable)
    }

    /// Whole Hangul made of syllables people use.
    func readsAsKorean(_ keys: String) -> Bool {
        guard let composed = HangulComposer.compose(keys: keys) else { return false }
        return readsAsKorean(composed)
    }

    func readsAsKorean(_ composed: HangulComposer.Result) -> Bool {
        guard composed.strayJamo.isEmpty else { return false }
        return composed.syllables.allSatisfy { korean.syllableLogProbability($0) > KoreanModel.unknownSyllableLogP }
    }

    /// The front as English (log-probability of the word); nil when it can't be one. `asName`:
    /// an unknown word written as a name (a capital, then lowercase) is as likely as any word to
    /// have this particle after it.
    func frontScore(_ front: String, asName: Bool = false, forKoreanParticle: Bool = false) -> Double? {
        frontReading(front, asName: asName, forKoreanParticle: forKoreanParticle)?.score
    }

    /// `frontScore`, and whether the front is an acronym or a name typed with its capitals.
    func frontReading(_ front: String, asName: Bool = false, forKoreanParticle: Bool = false) -> (score: Double, capitals: Bool)? {
        guard front.count >= 2, front.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        // Capitals that are all shifted jamo in keys that spell clean Hangul are Korean typed
        // with shift (akffkRod: 말라깽, tkrlRns: 사기꾼), not an acronym or a name. So are capitals
        // in runs that each start on a Korean shift key, in two syllables or more people use:
        // Shift held on (RKFRMA, 깔끔 of 깔끔하다; rjtQNS, 것뿐). One syllable is still an acronym
        // (RNA, not 꿈), and so is one whose syllables nobody writes (TOEIC, not 썌땿).
        let composed = HangulComposer.compose(keys: front)
        let held = DubeolsikLayout.capitalRunsStartOnShiftKeys(front) && (composed?.syllables.count ?? 0) >= 2
            && composed.map(readsAsKorean(_:)) == true
        let korean = (held || front.allSatisfy { !$0.isUppercase || DubeolsikLayout.isKoreanShiftKey($0) })
            && composed.map { $0.strayJamo.isEmpty } == true
        // A listed acronym is one at any length (WYSIWYG, FORTRAN), not only of 2 to 6 capitals.
        if !korean, Self.isAcronym(front) || EnglishModel.acronyms.contains(front) { return (weights.acronym, true) }
        // A name scores lower the rarer its last part: macOS + 문서에서, not macOSans (Sans) + 서에서.
        if !korean, let level = nameLevel(front) {
            return (weights.name - weights.perLevel * Double(max(0, level - 10)), true)
        }
        // Two-letter consonant-only lowercase acronyms (ms, kb, mb, gb, px, pr, mm) and consonant-only
        // TitleCase names (Qt, Vs) before a Korean particle, when the front itself doesn't read as
        // clean Hangul (so/go/to stay Korean, and vowel-bearing Berk/Gork stay whole English rather
        // than splitting as Be+가/Go+가; Japanese particles still require 3 letters: so+が, me+で are
        // Japanese). Scored as unknown spelling (no dictionary floor), so real names like kraus or
        // Bork still beat the split on English spelling.
        if front.count == 2 {
            guard forKoreanParticle, !korean else { return nil }
            let spelling = english.averageLogProbability(front) * 2
            if front.allSatisfy(\.isLowercase), !front.contains(where: { "aeiou".contains($0) }),
               EnglishModel.acronyms.contains(front.uppercased()) {
                return (spelling - weights.unknownWord, false)
            }
            if asName, front.first!.isUppercase, front.dropFirst().allSatisfy(\.isLowercase),
               !front.lowercased().contains(where: { "aeiou".contains($0) }) {
                return (spelling - weights.unknownWord, false)
            }
            return nil
        }
        // Lowercase (or a capital at the start: a name, or the start of a sentence) needs
        // 3 letters: so + が, me + で are Japanese.
        guard front.count >= 3 else { return nil }
        let spelling = english.averageLogProbability(front) * Double(front.count)
        if let level = english.level(front), level <= EnglishModel.knownLevel {
            return (max(spelling, weights.knownBase - weights.perLevel * Double(level)), false)
        }
        // Written as a name, a capital then lowercase (Araso, Esc, Raycast), an unknown word takes
        // a core particle as often as a known one does (Araso가, Esc를): no `unknownFront` there.
        // Not before every suffix: names end in the keys of 도, 나, 이, 해 (Neleh, Kursk, Jordi,
        // Thiago) and of Japanese particles (Porto, Varga) far more often than Araso도 is typed.
        let name = asName && front.first!.isUppercase && front.dropFirst().allSatisfy(\.isLowercase)
        return (spelling - weights.unknownWord - (name ? 0 : weights.unknownFront), false)
    }

    /// GitHub, VSCode, iPhone, macOS: a capital inside, and the part from the last capital a
    /// known word (Hub, Code) or capitals (OS). Not APIdm. The SCOWL level of that last part
    /// (Code: 10, Hub: 35), 10 for capitals; nil when `front` isn't a name.
    func nameLevel(_ front: String) -> Int? {
        let chars = Array(front)
        guard chars.dropFirst().contains(where: \.isUppercase), chars.contains(where: \.isLowercase),
              let last = chars.lastIndex(where: \.isUppercase) else { return nil }
        if last == chars.count - 1 {
            // Ends in capitals (macOS): the run of them is the last part.
            var start = last
            while start > 0, chars[start - 1].isUppercase { start -= 1 }
            return chars.count - start >= 2 ? 10 : nil
        }
        // The last part starts at the last capital (Code of VSCode, Idm of APIdm).
        let part = String(chars[last...])
        guard part.count >= 3, english.isKnownWord(part) else { return nil }
        return english.level(part)
    }

    /// API, UI, PR: 2 to 6 capitals.
    static func isAcronym(_ front: String) -> Bool {
        (2...6).contains(front.count) && front.allSatisfy(\.isUppercase)
    }

    /// The whole token as Korean, per key. A capital with no shifted jamo (the S of Slack)
    /// can't be Korean.
    func koreanScore(_ keys: String) -> Double {
        koreanScore(keys, composed: HangulComposer.compose(keys: keys))
    }

    func koreanScore(_ keys: String, composed: HangulComposer.Result?) -> Double {
        guard !SplittingEngine.hasEnglishOnlyCapital(keys), let composed, !keys.isEmpty else { return -.infinity }
        let score = korean.score(composition: composed, keyCount: keys.count)
        if composed.strayJamo.isEmpty, isKoreanWordOrWordWithParticle(composed.text, allowOneSyllableNoun: true) {
            return max(score.averageLogProbability, weights.koreanWordFloor)
        }
        if !composed.strayJamo.isEmpty, !composed.syllables.isEmpty {
            return score.averageLogProbability - weights.brokenKorean / Double(keys.count)
        }
        return score.averageLogProbability
    }

    /// The whole token as kana, per key: only what keeps it from splitting, as the decision
    /// engine reads a capital as English. Capitals after the first letter aren't romaji
    /// (UIde is UI + で); one at the start may begin a sentence (Kyouha stays whole).
    func japaneseScore(_ keys: String) -> Double {
        guard !keys.dropFirst().contains(where: \.isUppercase), let score = japanese?.score(keys: keys) else { return -.infinity }
        return score.averageLogProbability + weights.japaneseOffset
    }

    func rawJapaneseScore(_ keys: String, composed: RomajiComposer.Result) -> Double? {
        guard !keys.dropFirst().contains(where: \.isUppercase), let japanese, JapaneseModel.canScoreKeys(keys) else { return nil }
        return japanese.score(composition: composed, keyCount: keys.count, partial: false).averageLogProbability
    }

    /// Particles that attach to a one-syllable noun (`색과`, `행도`, `애가`): excludes `처럼`/`보다` and
    /// verbal endings (`해`), which would turn English suffixes (`Hidalgo` → Hid+미해, `Ghostty처럼`
    /// → Ghost+쇼처럼) into false noun+particle words.
    private static let oneSyllableNounParticles: Set<String> = coreKorean.subtracting(["처럼", "보다", "까지", "부터", "한테"])

    /// 핸들, 소문은, 책과, 색과, 행도: a word of the vocabulary/sentence lists (or an attested
    /// one-syllable noun), or one with a particle or ending in the form the word's last syllable
    /// takes (씨를, not 씨이 or 씨을).
    func isKoreanWordOrWordWithParticle(_ hangul: String, allowOneSyllableNoun: Bool = false) -> Bool {
        if korean.isVocabularyWord(hangul) || korean.isKnownWord(hangul)
            || (allowOneSyllableNoun && korean.isOneSyllableNoun(hangul)) { return true }
        let chars = Array(hangul)
        return chars.count > 1 && (1..<chars.count).contains { cut in
            let stem = String(chars[..<cut])
            let particle = String(chars[cut...])
            let validStemAndParticle = ((korean.isVocabularyWord(stem) || korean.isKnownWord(stem)) && MixedWord.suffixes.contains(particle))
                || (allowOneSyllableNoun && stem.count == 1 && korean.isOneSyllableNoun(stem) && Self.oneSyllableNounParticles.contains(particle))
            return validStemAndParticle
                && MixedWord.finalSound(of: chars[cut - 1]).flatMap { MixedWord.particleAgrees(particle, final: $0) } != false
        }
    }
}
