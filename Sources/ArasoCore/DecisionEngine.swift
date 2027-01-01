import Foundation

public enum Language: String, Codable, Sendable {
    case english
    case korean
    /// English word + Korean particle/ending, e.g. `github에` (see `MixedWord`).
    case mixed
    /// Romaji typed as Japanese (rendered as hiragana; kanji conversion happens on Space).
    case japanese

    /// The language a sentence continues in after this word.
    public var sentenceLanguage: Language {
        switch self {
        case .english: return .english
        case .korean, .mixed: return .korean
        case .japanese: return .japanese
        }
    }

    /// What Esc switches to: english → mixed (when the keys split) → korean →
    /// japanese (when enabled) → english. Readings that can't exist for these keys
    /// are skipped (no Korean for "ra-men"), and so are garbled ones (dkssud as
    /// Japanese: dkっすd; loose consonants and ㅜ/ㅠ such as ㅁㅊ or ㅜㅜ aren't garbled) as long as a clean alternative exists — a typo can still
    /// be forced into its language when nothing reads cleanly. `splits`: whether the engine
    /// splits the keys (x에, hello월드 as well as github에); left out, the particle split decides.
    public func next(for keys: String, japanese: Bool = false, korean: Bool = true, splits: Bool? = nil) -> Language {
        let cycle = cycle(for: keys, japanese: japanese, korean: korean, splits: splits)
        guard let index = cycle.firstIndex(of: self) else { return cycle.first ?? .english }
        return cycle[(index + 1) % cycle.count]
    }

    /// The readings `next` goes through for these keys, in order (this one among them, even
    /// when garbled, so it can be cycled away from). With `korean` off neither Korean nor a split.
    public func cycle(for keys: String, japanese: Bool = false, korean: Bool = true, splits: Bool? = nil) -> [Language] {
        // A z arrow on its own reads as the arrow first, and one press of the switch key is 키.
        let order: [Language] = japanese && RomajiComposer.isArrowAlone(keys) ? [.japanese, .korean, .english, .mixed]
            : [.english, .mixed, .korean, .japanese]
        let available = order.filter { language in
            switch language {
            case .english: return true
            case .mixed: return korean && (splits ?? (MixedWord.split(keys) != nil))
            case .korean: return korean && HangulComposer.composeEachRun(keys) != nil
            case .japanese: return japanese
            }
        }
        let clean = available.filter { language in
            switch language {
            case .english, .mixed: return true
            case .korean: return HangulComposer.composeEachRun(keys)?.allSatisfy { $0.strayJamo.isEmpty || $0.isJamoAbbreviation } == true
            case .japanese: return RomajiComposer.compose(keys).strayLetters == 0
            }
        }
        return clean.count >= 2 ? available.filter { clean.contains($0) || $0 == self } : available
    }
}

/// What the engine knows besides the token itself.
public struct DecisionContext: Sendable {
    /// Language of the previously committed word, if it is recent enough to matter.
    public var previousLanguage: Language?
    /// Surrounding sentence's language when `previousLanguage` is a single word of another
    /// language embedded in it (`[A, A, B]` with `A != B`, e.g. `머지하지 말고 rebase 해`).
    public var earlierLanguage: Language?
    /// The token is still being typed (used for the live preview).
    public var partial: Bool
    /// The language the user corrected these keys to once (a weak dictionary entry).
    public var nudge: Language?
    /// The app typed into, for the user's dictionary entries limited to apps.
    public var app: String?
    /// Japanese is a reading here, if the engine has its model: false in an app that turns it off
    /// (`AppPolicy.japanese`), where the words are decided as with Japanese off everywhere.
    public var japanese: Bool
    /// Korean is a reading here: false with it off in the settings or the app (`AppPolicy.korean`).
    public var korean: Bool
    /// The Hangul the word is typed straight after, no space between (the 환 of 환 + dudgkqslek):
    /// `SplittingEngine` reads the keys as the rest of that word when they make one.
    public var hangulBefore: String
    /// The word is typed straight after a digit (the qns of 30qns-1tlrks, 30분-1시간): its first
    /// letters are read as those after a digit inside a word are (`SplittingEngine.decideJoined`).
    public var digitBefore: Bool

    public init(previousLanguage: Language? = nil, earlierLanguage: Language? = nil, partial: Bool = false,
                nudge: Language? = nil, app: String? = nil, japanese: Bool = true, korean: Bool = true,
                hangulBefore: String = "", digitBefore: Bool = false) {
        self.previousLanguage = previousLanguage
        self.earlierLanguage = earlierLanguage
        self.partial = partial
        self.nudge = nudge
        self.app = app
        self.japanese = japanese
        self.korean = korean
        self.hangulBefore = hangulBefore
        self.digitBefore = digitBefore
    }
}

public struct Decision: Sendable {
    public let language: Language
    /// 0.5 = coin flip, 1.0 = certain.
    public let confidence: Double
    /// What should be committed for this decision.
    public let output: String
    /// Human-readable reasoning, for the CLI and debugging.
    public let explanation: String
    /// The second most likely language, when the engine compared several.
    public var runnerUp: Language? = nil
    /// How many characters at the start of `output` are a word of the user's dictionary that
    /// won (one learned for good or added by hand): all of it, or the word before a particle
    /// (ghostty in ghostty에). Nil when the dictionary didn't decide.
    public var remembered: Int? = nil
    /// The keys of that dictionary word (ghostty for ghosttydp).
    public var rememberedKeys: String? = nil

    public init(language: Language, confidence: Double, output: String, explanation: String, runnerUp: Language? = nil) {
        self.language = language
        self.confidence = confidence
        self.output = output
        self.explanation = explanation
        self.runnerUp = runnerUp
    }
}

/// A local decider that maps raw QWERTY keystrokes of one word to a language.
/// The heuristic engine below is the default; a model-backed engine (e.g. a
/// fine-tuned on-device classifier) can implement the same protocol.
public protocol DecisionEngine: Sendable {
    func decide(_ keys: String, context: DecisionContext) -> Decision
}

extension DecisionEngine {
    /// Renders `keys` in a given language regardless of what the engine would pick.
    public func render(_ keys: String, as language: Language) -> String {
        switch language {
        case .english: return keys
        case .korean: return HangulComposer.compose(keys: keys)?.text ?? HangulComposer.composeRuns(keys)
        case .mixed:
            // The engine's own split (hello월드, github에); the particle split for engines without one.
            let decision = decide(keys, context: DecisionContext())
            return decision.language == .mixed ? decision.output : MixedWord.split(keys)?.text ?? keys
        case .japanese: return RomajiComposer.compose(keys).text
        }
    }
}

/// Scores the same keystrokes as English (character trigrams + word list), Korean
/// (2-set syllables) and, when enabled, Japanese (romaji → kana trigrams), each as
/// average log-probability per keystroke, nudges the previous word's language, and
/// picks the best. Confidence comes from the gap to the runner-up.
public final class HeuristicEngine: DecisionEngine, @unchecked Sendable {
    public let english: EnglishModel
    public let korean: KoreanModel
    /// Nil when Japanese is off or its model isn't available.
    public let japanese: JapaneseModel?

    /// Added to the previous word's language score: people mostly stay in one language.
    public var contextBias = 0.8
    /// Bias after Japanese text. Raising it to 1.2 recovered 1 of 2,590 held-out phrases
    /// but tripled common English words turning into kana right after Japanese (0.5% → 1.6%).
    public var japaneseContextBias = 0.8
    /// Shifts Japanese scores to the English/Korean scale (kana trigrams over ~80 symbols
    /// per ~2 keys read differently from letter trigrams). Tuned on held-out data so that
    /// English words almost never turn into kana.
    public var japaneseOffset = 0.5
    /// Shifts Korean scores (used when the syllable model changes scale).
    public var koreanOffset = 0.0
    /// Taken off the dictionary floor for rarer English words (SCOWL levels 40–50: dork,
    /// ahem), so a common Korean word with the same keys (애가, 모든) wins the tie.
    public var rareWordFloorPenalty = 0.3
    /// The previous word's pull is scaled by this when the keys are a known word of another
    /// language and not of the previous one (내가 after English, `for` after Korean): that's
    /// someone switching language, not a stray reading.
    public var switchBiasFactor = 0.25
    /// Score floors for a Korean word seen in real text (two or more syllables, one), the
    /// counterpart of the English dictionary floor: 내가, 무슨 stay Korean after English.
    /// A word only in the wider vocabulary (닥터, 했죠: too rare for Tatoeba's sentences), or a
    /// noun the lists have only with a particle (혜택), gets the long floor too, unless the keys
    /// are an English word: that list comes from subtitles, and work (재가) or ahem (모드) must
    /// stay English.
    public var koreanKnownFloor = (long: -1.4, short: -2.0)
    /// Score floors (in the post-offset scale) for a frequent Japanese kana word seen in
    /// Japanese text (それ, もの, ため, もっと, なん…), applied in Japanese context when the keys
    /// aren't an everyday SCOWL level-10 English word (you, made, same stay English).
    public var japaneseKnownFloor = (long: -1.4, short: -2.0)

    /// How far Japanese must lead before a known English word is turned into kana
    /// outside Japanese text.
    public var englishWordProtection = 1.0
    /// Added to the language the user corrected the keys to once (`DecisionContext.nudge`):
    /// as much as the previous word's pull, so a close call turns and a clear one doesn't.
    public var correctionBias = 0.8

    /// What counts as a Japanese phrase for `switchBiasFactor`, the counterpart of a known English
    /// or Korean word: keys the English list doesn't know that read as clean kana, this many or
    /// more, at this kana score per key or better (いぬまにせんたく after English). Shorter clean
    /// kana (tai, shi, karan) are names and abbreviations more often than Japanese typed after
    /// English. Tuned on the held-out phrases: at -3.5 an English word starts turning into kana.
    public var japanesePhrase = (kana: 4, score: -3.0)

    public let segmenter: JapaneseSegmenter?

    public init(english: EnglishModel = .shared, korean: KoreanModel = .shared,
                japanese: JapaneseModel? = nil) {
        self.english = english
        self.korean = korean
        self.japanese = japanese
        segmenter = japanese.map { JapaneseSegmenter(english: english, japanese: $0) }
    }

    public func decide(_ keys: String, context: DecisionContext) -> Decision {
        // A number is a number, also where 3-set types ㅋ on 0 (00 has ㅋㅋ as a reading to switch to).
        if !keys.isEmpty, keys.allSatisfy(\.isNumber) {
            return Decision(language: .english, confidence: 0.99, output: keys, explanation: "a number")
        }
        // Shift on a key that has no shifted jamo (e.g. "Hello", "API") is only ever English,
        // unless it lingers from a Korean shift key onto the next key (djEJs 어떤, dPFmf 예를) or
        // is held from one over whole Hangul (RKFRMAgkek 깔끔하다): then the scores decide.
        if DubeolsikLayout.hasEnglishOnlyCapital(keys) {
            return Decision(language: .english, confidence: 0.99, output: keys, explanation: "uppercase outside QWERTOP")
        }
        // Held Shift reads as Korean over whole Hangul only. A consonant left over is the next
        // syllable on its way while typing (깔끔ㅎ of 깔끔하다), but a word that ends on one was
        // English: Colemak's GMTs (쓸ㅇ), WYSIWYGs.
        if !context.partial, DubeolsikLayout.hasHeldOverCapital(keys),
           HangulComposer.compose(keys: keys)?.endsWithPendingConsonant == true {
            return Decision(language: .english, confidence: 0.99, output: keys, explanation: "held Shift over a stray consonant")
        }
        let japanese = context.japanese ? self.japanese : nil
        let segmenter = context.japanese ? self.segmenter : nil
        // With the z keys typing marks, keys that are one arrow on their own (zl →) are the arrow:
        // asked for by turning the setting on. The switch key gives 키 (`Language.cycle`).
        if japanese != nil, RomajiComposer.isArrowAlone(keys) {
            return Decision(language: .japanese, confidence: 0.99, output: RomajiComposer.compose(keys).text,
                            explanation: "a z arrow", runnerUp: context.korean ? .korean : .english)
        }

        var e = english.averageLogProbability(keys.filter(\.isLetter))
        // Also while typing: the preview must show what Space/Return will commit.
        // A capital on a Korean shift key after the first letter (wOrk is 쟤가, dOrk 얘가) is nobody's
        // way of typing work: no dictionary floor, and a Korean word the keys spell gets its own. A
        // leading capital (Eh) or a lingering one on another key (THe) is still the word.
        let known = english.isKnownWord(keys) && !keys.dropFirst().contains { $0.isUppercase && DubeolsikLayout.isKoreanShiftKey($0) }
        let rareEnglish = known && (english.level(keys) ?? 0) > EnglishModel.extraLevel
        if known {
            // Short dictionary words collide with real Korean (go=해, so=내, do=애),
            // so they get a weaker boost and leave room for context to decide.
            var floor: Double = keys.count >= 4 ? -1.4 : (keys.count == 3 ? -2.0 : -2.6)
            // to, so, go, do (SCOWL level 10): everyday English just above a one-syllable Korean word
            // (새, 내, 해, 애), so they stay English unless the previous word was Korean (`eh` at level 20
            // stays below 도/또).
            if keys.count == 2, (english.level(keys) ?? 99) <= 10 { floor = koreanKnownFloor.short + 0.1 }
            if rareEnglish { floor -= rareWordFloorPenalty }
            e = max(e, floor)
        }
        if !known, keys.contains(where: { !$0.isLetter }) { e -= 3 } // "ra-men", "kan'i" aren't English

        let inKoreanContext = context.previousLanguage?.sentenceLanguage == .korean
            || context.earlierLanguage?.sentenceLanguage == .korean || context.nudge == .korean
        var k = context.korean ? korean.score(keys: keys, partial: context.partial) : nil
        let shiftedSingleSyllable = !known && keys.count >= 3 && e < -2.8
            && keys.first.map({ $0.isUppercase && DubeolsikLayout.isKoreanShiftKey($0) }) == true
            && keys.dropFirst().allSatisfy(\.isLowercase)
            && k.map({ $0.composition.strayJamo.isEmpty && $0.composition.syllables.count == 1
                && korean.knowsSyllable($0.composition.syllables[0]) }) == true
        let knownKorean = k.map {
            let text = $0.composition.text
            guard $0.composition.strayJamo.isEmpty else { return false }
            if korean.isKnownWord(text) || shiftedSingleSyllable { return true }
            if $0.composition.syllables.count == 1, korean.isOneSyllableNoun(text),
               inKoreanContext || (!known && keys.count >= 3) { return true }
            return !known && (korean.isVocabularyWord(text) || korean.isKnownStem(text))
        } ?? false
        let onlyRareKorean = !knownKorean && !known && k.map {
            $0.composition.strayJamo.isEmpty && korean.isRareVocabularyWord($0.composition.text)
        } == true
        // A Korean vocabulary word (count >= 10) colliding with a rare SCOWL 40-50 English word
        // (claus=치면, ahem=모드, flan=리무, dirks=야간, thans=소문), or a frequent Korean word
        // (count >= 50) in Korean context colliding with a SCOWL 35+ word (gowns=해준), gets a floor
        // that keeps standalone/after-English English while flipping after Korean.
        let vocabAgainstRareEnglish = !knownKorean && k.map {
            guard $0.composition.strayJamo.isEmpty else { return false }
            let text = $0.composition.text
            if korean.isVocabularyWord(text) {
                if rareEnglish { return true }
                return inKoreanContext && known && (english.level(keys) ?? 0) >= EnglishModel.extraLevel
                    && korean.vocabularyCount(text) >= 50
            }
            // Inflected 2+ syllable Korean forms attested by sentence syllable bigrams win after Korean.
            return inKoreanContext && rareEnglish && $0.composition.syllables.count >= 2 && korean.hasAttestedBigram(text)
        } == true
        if let score = k, knownKorean {
            let shortFloor = (!known && keys.count >= 3) ? -1.65 : koreanKnownFloor.short
            let floor = score.composition.syllables.count >= 2 ? koreanKnownFloor.long : shortFloor
            k = KoreanModel.Score(averageLogProbability: max(score.averageLogProbability, floor), composition: score.composition)
        } else if let score = k, onlyRareKorean {
            // Words seen <10 times in subtitles (촉매=2) beat non-English keys (`chrao`) standalone,
            // without overriding natural English names (`andi`→무야, `shan`→노무, `theo`→소대) after English.
            k = KoreanModel.Score(averageLogProbability: max(score.averageLogProbability, -2.2), composition: score.composition)
        } else if let score = k, vocabAgainstRareEnglish {
            let floor = (score.composition.syllables.count >= 2 ? koreanKnownFloor.long : koreanKnownFloor.short)
                - (rareEnglish ? rareWordFloorPenalty + 0.1 : 0.1)
            k = KoreanModel.Score(averageLogProbability: max(score.averageLogProbability, floor), composition: score.composition)
        }
        // A dictionary English word may already be complete, and so are chat jamo (ㅜㅜ): score
        // the Japanese reading as finished too, so the preview shows what Space will commit
        // ("to" stays to, not と; nn shows ㅜㅜ, not ん that Space turned into ㅜㅜ). So is a
        // doubled consonant with nothing after its っ (ff, ww): no Japanese word is only っ, so
        // it isn't one on its way (ff showed っf and went in as ff); って (tte) still is.
        let inJapaneseContext = context.previousLanguage?.sentenceLanguage == .japanese
            || context.earlierLanguage?.sentenceLanguage == .japanese || context.nudge == .japanese
        let chat = k?.composition.isChat == true
        // A capital is never romaji: Japanese IMEs type ⇧ letters as themselves (⇧O is O, not お).
        // Outside Japanese conversion, a finished single ASCII letter (`o`, `e`, `u`, `n`) isn't a
        // Japanese phrase; outside Japanese context, `yi`/`wu` and repeated-letter runs (`iii`, `ooo`)
        // aren't either.
        let j: JapaneseModel.Score?
        let romajiLower = LatinLayout.romajiKeys(keys).lowercased()
        let skipJapanese = (!context.partial && keys.count == 1)
            || (!inJapaneseContext && (romajiLower == "yi" || romajiLower == "wu" || Self.isAllSameLetter(keys)))
        if let japanese, !skipJapanese, !keys.contains(where: \.isUppercase), JapaneseModel.canScoreKeys(keys) {
            if context.partial && !known && !chat {
                let partialComposition = RomajiComposer.compose(keys, partial: true)
                j = partialComposition.isOnlySokuon
                    ? japanese.score(keys: keys, partial: false)
                    : japanese.score(composition: partialComposition, keyCount: keys.count, partial: true)
            } else {
                let scored = japanese.score(keys: keys, partial: false)
                j = scored?.composition.isOnlySokuon == true ? nil : scored
            }
        } else {
            j = nil
        }
        // English words inside a Japanese phrase (googlede…) score as segmented Japanese,
        // not as kana with stray letters. Only 3+ kana spans count here (`githubで` is handled by
        // `SplittingEngine`, so `chemo` doesn't become `cheも`).
        var segmented: (segments: [JapaneseSegmenter.Segment], score: Double)?
        if let j, j.composition.strayLetters > 0, let segmenter, let candidate = segmenter.scoredSegments(keys),
           Self.segmentedKanaCount(candidate.segments) >= 3 {
            segmented = candidate
        }
        let japaneseScore = j.map { j in
            max(j.averageLogProbability, (segmented?.score).map { $0 / Double(keys.count) } ?? -.infinity)
        }
        // A Japanese kana word (2+ kana, 3+ keys) in Japanese context gets a floor matching
        // English/Korean:
        // - against unknown or rare English (SCOWL > extraLevel: mono, tara, nan, ike, mae, hon):
        //   any word in `japanese_words.txt` (count >= 10) qualifies.
        // - against everyday SCOWL 20–35 English: only a high-frequency Japanese word
        //   (`isCommonWord`, count >= 200: sore, tame, motto, wake, mama, ore, dame) qualifies,
        //   so rarer collisions (don, mate, nose, shine, opera, bare) stay English.
        // - core SCOWL 10 English (you, made, make, take, same, home, name) stays English.
        // Checked on the finished reading while typing too: a trailing `n` (`hon`, `shin`) stays
        // pending in partial mode, so checking only `j` would mismatch the preview and the commit.
        let knownJapaneseWord: Bool
        if inJapaneseContext, let j, let japanese, keys.count >= 3, j.composition.strayLetters == 0 {
            let finished = (context.partial && !j.composition.pending.isEmpty)
                ? RomajiComposer.compose(keys, partial: false)
                : j.composition
            if finished.isClean {
                let englishLevel = known ? (english.level(keys) ?? 0) : Int.max
                if englishLevel > EnglishModel.extraLevel {
                    knownJapaneseWord = japanese.isKnownWord(finished.text)
                } else if englishLevel > 10 {
                    knownJapaneseWord = japanese.isCommonWord(finished.text)
                } else {
                    knownJapaneseWord = false
                }
            } else {
                knownJapaneseWord = false
            }
        } else {
            knownJapaneseWord = false
        }
        var scores: [(Language, Double)] = [(.english, e)]
        if let k { scores.append((.korean, k.averageLogProbability + koreanOffset)) }
        if let japaneseScore {
            var ja = japaneseScore + japaneseOffset
            if knownJapaneseWord {
                let floor = keys.count >= 4 ? japaneseKnownFloor.long : japaneseKnownFloor.short
                ja = max(ja, floor)
            }
            scores.append((.japanese, ja))
        }
        if let previous = context.previousLanguage?.sentenceLanguage, let i = scores.firstIndex(where: { $0.0 == previous }) {
            var bias = previous == .japanese ? japaneseContextBias : contextBias
            // A rare English word (ths, dork, aha, dorian: SCOWL above `extraLevel`) doesn't hold the
            // pull against a Korean or Japanese word on the same keys, nor pull away from Korean
            // against a Korean vocabulary word (치면, 모드, 리무, 야간).
            let knownEnglish = known && ((!knownKorean && !vocabAgainstRareEnglish && !knownJapaneseWord) || !rareEnglish)
            // Judged on the finished reading while typing too: the preview must show what Space commits,
            // a kana score without the end of the phrase runs higher (ふっりれき passed as one), and a
            // last n is pending while typing, so the partial reading of すみません isn't clean.
            let knownJapanese: Bool
            if knownJapaneseWord {
                knownJapanese = true
            } else if !known, let j, j.composition.strayLetters == 0 {
                let finished = context.partial ? japanese?.score(keys: keys, partial: false) : j
                knownJapanese = finished.map {
                    guard $0.composition.isClean else { return false }
                    if $0.composition.kanaCount >= japanesePhrase.kana,
                       $0.averageLogProbability >= (keys.count >= 6 ? -3.85 : japanesePhrase.score) {
                        return true
                    }
                    // 3-kana clauses of 6+ keys (`とする`, `たこと`, `てれば`, `にねて`, `でそこ`) after English,
                    // without turning 3-kana proper names (`mitsuko`, `takeda`, `mizuki`) into kana.
                    guard keys.count >= 6, $0.composition.kanaCount == 3 else { return false }
                    if $0.averageLogProbability >= -2.15 { return true }
                    return $0.averageLogProbability >= -2.75
                        && ($0.composition.text.hasSuffix("て") || $0.composition.text.hasSuffix("で")
                            || $0.composition.text.hasSuffix("ば") || $0.composition.text.hasPrefix("で"))
                } ?? false
            } else {
                knownJapanese = false
            }
            let knownIn: [Language: Bool] = [.english: knownEnglish, .korean: knownKorean, .japanese: knownJapanese]
            if knownIn[previous] == false, knownIn.contains(where: { $0.key != previous && $0.value }) {
                bias *= switchBiasFactor
            }
            if let earlier = context.earlierLanguage?.sentenceLanguage, earlier != previous,
               let earlierIndex = scores.firstIndex(where: { $0.0 == earlier }) {
                // One foreign word embedded in a sentence of `earlier` (`머지하지 말고 rebase 해`,
                // `I love 한글 so much`, `これは API それ`): dampen the lone word's pull and keep a
                // gentle pull from the surrounding sentence.
                var earlierBias = (earlier == .japanese ? japaneseContextBias : contextBias) * 0.5
                if knownIn[earlier] == false, knownIn.contains(where: { $0.key != earlier && $0.value }) {
                    earlierBias *= switchBiasFactor
                }
                scores[i].1 += bias * 0.25
                scores[earlierIndex].1 += earlierBias
            } else {
                scores[i].1 += bias
            }
        }
        if let nudge = context.nudge, nudge != .mixed, let i = scores.firstIndex(where: { $0.0 == nudge }) {
            scores[i].1 += correctionBias
        }
        scores.sort { $0.1 > $1.1 }

        // A dictionary English word only becomes kana on a clear win, unless we're already
        // in Japanese text or the user corrected it to Japanese once (where "same", "sake", "kite" are Japanese words).
        // Core SCOWL 10 English (`you` vs よう) stays English even in Japanese context unless Japanese
        // leads clearly; outside Japanese context, any known English word or short non-phrase romaji
        // after English/Korean (`mitsuko`, `takeda`, `ganga`, `hari`) requires a clear Japanese win.
        let coreEnglishInJapanese = inJapaneseContext && known && (english.level(keys) ?? 99) <= 10 && k?.composition.strayJamo.isEmpty != true
        let shortRomajiInOtherLanguage: Double? = {
            guard !inJapaneseContext, let prev = context.previousLanguage?.sentenceLanguage, prev != .japanese,
                  let j else { return nil }
            let finished = (context.partial && !j.composition.pending.isEmpty)
                ? RomajiComposer.compose(keys, partial: false)
                : j.composition
            guard finished.isClean, finished.kanaCount <= 3 else { return nil }
            // Common Japanese words (`とり`, count >= 135) and high-scoring/conjugated 3-kana clauses
            // (`とする`, `たこと`, `てれば`, `でそこ`) switch freely; unlisted proper names (`mitsuko`,
            // `takeda`, `mizuki`, `ganga`, `hari`) stay English unless Japanese leads clearly.
            if japanese?.isCommonWord(finished.text) == true { return nil }
            if keys.count >= 6, finished.kanaCount == 3 {
                let raw = (context.partial ? japanese?.score(keys: keys, partial: false) : j)?.averageLogProbability ?? -.infinity
                if raw >= -2.15 || finished.text.hasSuffix("て") || finished.text.hasSuffix("で")
                    || finished.text.hasSuffix("ば") || finished.text.hasPrefix("で") {
                    return nil
                }
            }
            return prev == .english ? 1.0 : 0.25
        }()
        if scores[0].0 == .japanese, let englishIndex = scores.firstIndex(where: { $0.0 == .english }) {
            let gap = scores[0].1 - scores[englishIndex].1
            if coreEnglishInJapanese, gap < 0.6 {
                scores.swapAt(0, englishIndex)
            } else if known, !inJapaneseContext, gap < englishWordProtection {
                scores.swapAt(0, englishIndex)
            } else if let required = shortRomajiInOtherLanguage, gap < required {
                scores.swapAt(0, englishIndex)
            }
        }

        let (language, best) = scores[0]
        let runnerUp = scores.count > 1 ? scores[1] : nil
        let margin = best - (runnerUp?.1 ?? best - 5)
        let confidence = 1 / (1 + exp(-margin * 2))
        let output: String
        switch language {
        case .korean: output = k?.composition.text ?? keys
        case .japanese: output = segmented.map { JapaneseSegmenter.text($0.segments) } ?? j?.composition.text ?? keys
        default: output = keys
        }
        let detail = scores.map { String(format: "%@=%.2f", String($0.0.rawValue.prefix(2)), $0.1) }.joined(separator: " ")
        return Decision(language: language, confidence: confidence, output: output,
                        explanation: detail + (known ? " (dict)" : "") + String(format: " margin=%+.2f", margin),
                        runnerUp: runnerUp?.0)
    }

    private static func isAllSameLetter(_ keys: String) -> Bool {
        guard keys.count >= 3, let first = keys.lowercased().first else { return false }
        return keys.lowercased().allSatisfy { $0 == first }
    }

    private static func segmentedKanaCount(_ segments: [JapaneseSegmenter.Segment]) -> Int {
        segments.reduce(0) { sum, seg in
            if case .japanese(_, let kana) = seg { return sum + kana.count }
            return sum
        }
    }
}

