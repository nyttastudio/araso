import Foundation

extension InputSession {
    // MARK: - Private

    func decide(partial: Bool) -> Decision {
        // A segment of a URL or path goes in as typed, before the dictionary is asked (so in a
        // URL is so even where it was taught to be 내).
        if inURLRun {
            keptEnglishByStrict = false
            let decision = Decision(language: .english, confidence: 1, output: keys, explanation: "inside a URL or path")
            lastTrace = Trace(keys: keys, previous: previousLanguage, decision: decision, partial: partial)
            return decision
        }
        if let shortcut = shortcutReading(partial: partial) {
            // As sure as a split word, so a Strict app shows it too.
            keptEnglishByStrict = false
            let decision = Decision(language: shortcut.language, confidence: SplittingEngine.confidence,
                                    output: shortcut.text, explanation: "text replacement shortcut")
            lastTrace = Trace(keys: keys, previous: previousLanguage, decision: decision, partial: partial)
            return decision
        }
        // A word typed straight after a number in Japanese text is a counter when it is romaji
        // (3ji, 5fun, 3hon); a unit like km or pm has letters that aren't (5km stays English).
        if afterNumberInJapanese, keys.allSatisfy(\.isLetter) {
            let composed = RomajiComposer.compose(keys, partial: partial)
            if composed.strayLetters == 0 {
                keptEnglishByStrict = false
                let decision = Decision(language: .japanese, confidence: SplittingEngine.confidence,
                                        output: composed.text, explanation: "counter after a number")
                lastTrace = Trace(keys: keys, previous: previousLanguage, decision: decision, partial: partial)
                return decision
            }
        }
        // 3-set's 0 is ㅋ: after Korean, 0000 is ㅋㅋㅋㅋ (a number to the engine, which a switch key gives).
        if typesSebeolsik, previousLanguage == .korean, startsAfterHangul, Sebeolsik.isLaughter(keys) {
            keptEnglishByStrict = false
            let decision = Decision(language: .korean, confidence: SplittingEngine.confidence,
                                    output: HangulComposer.compose(keys: keys)?.text ?? keys, explanation: "ㅋ on 3-set's 0 after Korean")
            lastTrace = Trace(keys: keys, previous: previousLanguage, decision: decision, partial: partial)
            return decision
        }
        var d = engine.decide(keys, context: DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, partial: partial, app: app, japanese: japaneseEnabled, korean: koreanEnabled, hangulBefore: hangulBefore, digitBefore: digitBefore))
        // A word learned as Japanese while Japanese was on: with it off, the engine without what
        // was learned decides it (sushi stays sushi, not すし). Turned on again, it is learned again.
        if d.language == .japanese, !japaneseEnabled {
            d = engine.base.decide(keys, context: DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, partial: partial, app: app, japanese: japaneseEnabled, korean: koreanEnabled, hangulBefore: hangulBefore, digitBefore: digitBefore))
        }
        // While typing, a consonant at the end may still be waiting for its vowel, which keeps
        // Japanese close and a Korean word under a Strict app's threshold until the word ends
        // (qud: 0.60 while typed, 0.98 at Space). The word as it would go in now decides, so the
        // preview shows what Space commits (병), not English that turns Korean on Space.
        if partial, d.language == .korean, d.confidence < policy.conversionThreshold {
            let now = engine.decide(keys, context: DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, partial: false, app: app, japanese: japaneseEnabled, korean: koreanEnabled, hangulBefore: hangulBefore, digitBefore: digitBefore))
            if now.language == .korean, now.confidence >= policy.conversionThreshold { d = now }
        }
        // Typed with Caps Lock, keys that are loose jamo throughout, two or more, are an acronym
        // (RST, RD, DDR): the capitals that made them English without Caps Lock are gone, and as
        // lowercase they read as chat jamo (ㄱㄴㅅ). The same while typing and at Space, so what is
        // shown goes in; a word with a syllable in it (안녕ㄱ) and one jamo alone (ㅎ, on its way
        // to 하면) read as without Caps Lock. English the engine chose by a hair over Korean gets the
        // same certainty, so the ㄱ shown on RD's first key doesn't hold on through the hysteresis;
        // over Japanese it stays as it was (hon is ほん). A word the dictionary remembers keeps its
        // language.
        if capsWord, d.language == .korean || d.language == .english && d.runnerUp == .korean,
           engine.rememberedLanguage(keys, app: app) == nil,
           let composed = HangulComposer.compose(keys: keys), composed.units.count >= 2, composed.syllables.isEmpty {
            d = Decision(language: .english, confidence: 1, output: keys, explanation: "Caps Lock: loose jamo")
        }
        let kept = d.language != .english && d.confidence < policy.conversionThreshold
        keptEnglishByStrict = kept && policy.conversionThreshold >= AppPolicy.strictThreshold && keys.count <= 3
        let decision = kept
            ? Decision(language: .english, confidence: 1 - d.confidence, output: keys,
                       explanation: String(format: "kept English (%.2f < %.2f); ", d.confidence,
                                           policy.conversionThreshold) + d.explanation)
            : d
        lastTrace = Trace(keys: keys, previous: previousLanguage, decision: decision, partial: partial)
        return decision
    }

    /// The language the current word will be committed in.
    func currentLanguage() -> Language {
        forced ?? pinned ?? committedLanguage()
    }

    /// What Space/Return commits without Esc: the full-word decision, except that a hesitant
    /// change away from the reading on screen doesn't win (unless Strict kept it English). The
    /// same rule as the preview, so what you see is what you get.
    func committedLanguage() -> Language {
        committedDecision().language
    }

    private func committedDecision() -> (language: Language, decision: Decision) {
        let d = decide(partial: false)
        guard let shown = enginePreview, shown != d.language else { return (d.language, d) }
        // A Japanese preview whose finished reading has mid-word stray ASCII letters (`dork` → どrk)
        // or a single kana plus stray consonant (`zig` → じg, `wos` → をs) isn't a finished Japanese
        // phrase: follow `d`, while multi-kana phrases with a trailing pending letter (`わたしはg`,
        // `今日はいい天気でs`, `うふぉs`) stay Japanese on Return.
        if shown == .japanese, !RomajiComposer.compose(keys).isClean, segmenter?.segment(keys) == nil {
            let partialKana = RomajiComposer.compose(keys, partial: true)
            if partialKana.strayLetters > 0 || partialKana.kanaCount <= 1 {
                return (d.language, d)
            }
        }
        // Japanese on screen, kana or kanji: Space converts it, unless the keys are an English
        // word. A short word reads as the start of a longer Japanese one while typed and as
        // English once it ends (zi showed 地 and zio じお, then went in as "zi", "zio"), and a
        // Strict app's short token kept English would go in as letters under its kana (ka under か).
        if shown == .japanese, d.language == .english,
           !EnglishModel.shared.isKnownWord(keys), RomajiComposer.compose(keys).isClean {
            return (shown, d)
        }
        return (isWeakFlipAllowed(to: d, from: shown) ? d.language : shown, d)
    }

    /// Mixed rendering in this session's app context, reusing an already-computed mixed decision
    /// so preview, commit, and cycling always produce the exact same split.
    private func mixedReading(_ keys: String, decision: Decision? = nil, digitBefore: Bool) -> String {
        if let decision, decision.language == .mixed { return decision.output }
        let decided = engine.decide(keys, context: DecisionContext(app: app, japanese: japaneseEnabled, korean: koreanEnabled, digitBefore: digitBefore))
        return decided.language == .mixed ? decided.output : MixedWord.split(keys)?.text ?? keys
    }

    /// Whether `decision` may replace the reading on screen: when it's confident, when it's
    /// a dictionary English word (which is what Space/Return will commit), or when a Strict app
    /// kept a short token English: there the typed letters win over a reading shown along the
    /// way (gs showed ㅎㄴ, but gst stays gst).
    private func isWeakFlipAllowed(to decision: Decision, from shown: Language) -> Bool {
        decision.confidence >= Self.previewFlipConfidence
            || (decision.language == .english && (keptEnglishByStrict || EnglishModel.shared.isKnownWord(keys)))
            || preview(as: shown) == nil
    }

    func updatePreview(_ client: TextClient) {
        if keys.isEmpty {
            heldBoundary = nil
            previewLanguage = nil
            enginePreview = nil
            client.setMarkedText("")
        } else if let forced = forced ?? pinned {
            previewLanguage = forced
            show(rendering(as: forced), client)
        } else {
            if !inURLRun, keys.count >= 5 {
                let composed = HangulComposer.compose(keys: keys)
                let split = splitOffKoreanBeforeOther(client, composed: composed)
                splitOffJapaneseBeforeKorean(client, composed: split ? HangulComposer.compose(keys: keys) : composed)
            }
            let decision = decide(partial: true)
            var language = decision.language
            // Hysteresis: a weak flip on one keystroke (わた → "wat" → わたし) isn't shown,
            // except into a dictionary English word, which is what Space/Return will commit.
            // An arrow alone (zl →) holds nothing: the key typed on is read afresh (hello 킹 went
            // in as hello →d, the arrow's 0.99 held against a Korean a little under the bar).
            if let shown = previewLanguage, shown != language, keys.count > 1,
               !(shown == .japanese && RomajiComposer.isArrowAlone(String(keys.dropLast()))),
               !isWeakFlipAllowed(to: decision, from: shown) {
                language = shown
            }
            previewLanguage = language
            enginePreview = language
            let display: String
            if language == .japanese {
                display = japaneseDisplay()
            } else if language == .mixed, decision.language == .mixed {
                display = decision.output
            } else {
                display = preview(as: language) ?? keys
            }
            show(display, client)
        }
    }

    /// The word being typed as a reading the user chose (a switch key) shows it.
    func rendering(as language: Language) -> String {
        switch language {
        case .japanese: return japaneseDisplay()
        case .korean: return hangul() ?? HangulComposer.composeRuns(keys)
        case .mixed: return mixedReading(keys, digitBefore: digitBefore)
        default: return engine.render(keys, as: language)
        }
    }

    /// A committed word's keys as they go in when cycled to `language`.
    func committedReading(_ keys: String, as language: Language, digitBefore: Bool = false) -> String {
        switch language {
        case .japanese: return JapaneseSegmenter.reading(of: keys, segmenter: segmenter)
        case .mixed: return mixedReading(keys, digitBefore: digitBefore)
        default: return engine.render(keys, as: language)
        }
    }

    /// The switch key's readings for `keys`, `language` selected; nil when there is nothing to
    /// choose between.
    /// `decided` is the reading the keys got before any switch: Araso's own unless the dictionary
    /// has them, then asked again without it, as the dictionary does when a switch goes back.
    func readings(of keys: String, as language: Language, decided: Language, digitBefore: Bool,
                  rendered: ((String, Language) -> String)? = nil) -> Readings? {
        let rendered = rendered ?? { self.committedReading($0, as: $1, digitBefore: digitBefore) }
        let cycle = language.cycle(for: keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: engineSplits(keys, digitBefore: digitBefore))
        guard cycle.count > 1, let selected = cycle.firstIndex(of: language) else { return nil }
        let remembered = engine.rememberedLanguage(keys, app: app)
        let once = engine.correctedOnce(keys, app: app)
        let own = remembered == nil && once == nil ? decided
            : engine.ownDecision(keys, context: DecisionContext(app: app, japanese: japaneseEnabled, korean: koreanEnabled, digitBefore: digitBefore)).language
        return Readings(texts: cycle.map { rendered(keys, $0) }, languages: cycle, selected: selected,
                        own: cycle.firstIndex(of: own), remembered: remembered.flatMap { cycle.firstIndex(of: $0) },
                        once: once.flatMap { cycle.firstIndex(of: $0) })
    }

    /// The word being composed as the marked text, with its boundary while it is held.
    func show(_ text: String, _ client: TextClient) {
        shownWord = heldBoundary(in: previewLanguage).map { text + String($0) } ?? text
        client.setMarkedText(shownWord)
    }

    /// An ASCII symbol that ends a word and is held with it in a `holdSpace` app: anything the
    /// input method types after a word except Space (held on its own terms) and digits (which
    /// commit the word and go to the app, as they do with holding off).
    static func isBoundarySymbol(_ ch: Character) -> Bool {
        ch.isASCII && ch != " " && !ch.isLetter && !ch.isNumber
    }

    static func isHangul(_ ch: Character) -> Bool {
        ("가"..."힣").contains(ch) || ("ㄱ"..."ㅣ").contains(ch)
    }

    /// Korean with another language typed straight after it reads as broken Hangul: 이력 then
    /// rireki (dlfurrireki, 이력갹다ㅑ), 오늘은 then google에서 (dhsmfdmsgoogledptj, 오늘은해ㅐ힏에서).
    /// When the keys only make Hangul with stray jamo, but a front of two or more ordinary
    /// syllables is followed by a known English word (or one with a particle) or by romaji the
    /// engine is sure is Japanese, the Korean goes in as typed and the rest carries on as its own
    /// word (live conversion and Space for candidates when it's Japanese: 이력履歴).
    @discardableResult
    private func splitOffKoreanBeforeOther(_ client: TextClient, composed: HangulComposer.Result?) -> Bool {
        guard koreanEnabled, keys.count >= 7, let composed, composed.isBroken,
              // A clean 2-syllable Korean prefix always produces at least two leading syllables in
              // the full composition: skip non-Korean runs (e.g. repeated consonants) in O(1).
              composed.units.count >= 2,
              composed.units.prefix(2).allSatisfy({ if case .syllable = $0 { return true }; return false }) else { return false }
        let chars = Array(keys)
        // Check for a valid Korean prefix before asking the full engine: most long English and
        // Japanese words have broken Hangul without any clean 2-syllable Korean prefix at all.
        var wholeIsKorean: Bool?
        for cut in 4...(chars.count - 3) {
            let front = String(chars[..<cut])
            guard let korean = HangulComposer.compose(keys: front) else { break }
            // Once a non-pending stray jamo appears, every longer prefix will also remain broken.
            if korean.isBroken { break }
            guard korean.strayJamo.isEmpty, korean.syllables.count >= 2,
                  korean.syllables.allSatisfy({ KoreanModel.shared.syllableLogProbability($0) > KoreanModel.unknownSyllableLogP }) else { continue }
            // Only what reads as Korean on its own: a Japanese phrase whose start happens to
            // spell Hangul (chanwo…, 초무をころした) stays whole. Judged without context, since
            // right after Japanese everything leans Japanese.
            if wholeIsKorean == nil {
                wholeIsKorean = engine.decide(keys, context: DecisionContext(partial: true, app: app, japanese: japaneseEnabled, korean: koreanEnabled)).language == .korean
            }
            guard wholeIsKorean == true else { return false }
            let back = String(chars[cut...])
            guard isOtherLanguageWord(back) else { continue }
            client.insertText(korean.text, replacing: nil)
            noteRun(korean.text)
            keys = back
            hangulBefore = "" // judged as a word of its own
            digitBefore = false
            syllableStart = nil
            pushSentenceLanguage(.korean)
            previewLanguage = nil
            enginePreview = nil
            return true
        }
        return false
    }

    /// A known English word, one with a Korean particle (google에서), or romaji the engine is
    /// sure is Japanese (no word starts with っ or ん: that cut takes a letter from the Korean).
    private func isOtherLanguageWord(_ keys: String) -> Bool {
        let decision = engine.decide(keys, context: DecisionContext(previousLanguage: .korean, partial: true, app: app, japanese: japaneseEnabled, korean: koreanEnabled))
        switch decision.language {
        case .english: return keys.count >= 3 && EnglishModel.shared.isKnownWord(keys)
        case .mixed: return true
        case .japanese:
            guard japaneseEnabled, decision.confidence >= 0.9, keys.count >= 4 else { return false }
            let romaji = RomajiComposer.compose(keys, partial: true)
            return romaji.strayLetters == 0 && romaji.text.first.map { $0 != "っ" && $0 != "ん" } ?? false
        case .korean: return false
        }
    }

    /// Japanese with Korean typed straight after it reads as broken Hangul: a particle
    /// (rirekifmf, 履歴를, not 갹다ㅑ를) or a word (kyouhaehtl…, 今日は도시락은). Once the Korean
    /// part is a particle or two ordinary syllables, the Japanese goes in (kanji with live
    /// conversion) and the rest carries on as Korean, so 를요, 에서 or 도시락은 can follow.
    private func splitOffJapaneseBeforeKorean(_ client: TextClient, composed: HangulComposer.Result?) {
        guard japaneseEnabled, koreanEnabled, keys.count >= 5,
              composed?.isBroken ?? true,
              // Keys that still spell romaji are more Japanese (kyouhago is きょうはご, not きょうは해).
              RomajiComposer.compose(keys, partial: true).strayLetters > 0 else { return }
        let chars = Array(keys)
        // The longest Japanese front first: きょうは|도시, not きょう|하ㄷ….
        for cut in stride(from: chars.count - 1, through: 3, by: -1) {
            let front = String(chars[..<cut]), back = String(chars[cut...])
            guard back.first.map(DubeolsikLayout.startsSyllable) == true,
                  let korean = HangulComposer.compose(keys: back), korean.strayJamo.isEmpty,
                  MixedWord.suffixes.contains(korean.text)
                    || (korean.syllables.count >= 2
                        && korean.syllables.allSatisfy({ KoreanModel.shared.syllableLogProbability($0) > KoreanModel.unknownSyllableLogP })),
                  RomajiComposer.compose(front).isClean,
                  // Not an English word with a particle (linderman isn't linで그무).
                  segmenter?.englishWithParticle(front) == nil,
                  case let decision = engine.decide(front, context: DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, app: app, japanese: japaneseEnabled, korean: koreanEnabled)),
                  decision.language == .japanese, decision.confidence >= 0.9 else { continue }
            keys = front
            let japanese = committedJapanese()
            client.insertText(japanese, replacing: nil)
            noteRun(japanese)
            keys = back
            hangulBefore = "" // judged as a word of its own
            digitBefore = false
            syllableStart = nil
            pushSentenceLanguage(.japanese)
            forced = .korean
            forcedByUser = false
            previewLanguage = nil
            enginePreview = nil
            return
        }
    }

    /// The preview only switches language mid-word when the new reading is at least this likely.
    static let previewFlipConfidence = 0.7

    /// The word so far rendered in `language`, or nil when it has no such reading.
    func preview(as language: Language) -> String? {
        switch language {
        case .english: return keys
        case .korean: return hangul() ?? (keys.contains(where: SplittingEngine.joinsWord) ? HangulComposer.composeRuns(keys) : nil)
        case .mixed:
            let text = mixedReading(keys, digitBefore: digitBefore)
            return text == keys ? nil : text
        case .japanese:
            // Only っ and letters (ss: っs) is no Japanese word, nor letters still waiting for their
            // vowels (ths, shown as typed), so it isn't a reading to hold on to: Space converted ths
            // to ＴＨＳ, and the next letter put it in without the space.
            guard japaneseEnabled else { return nil }
            let kana = RomajiComposer.compose(keys, partial: true)
            return kana.kanaCount == 0 || kana.isOnlySokuon ? nil : japaneseReading(partial: true)
        }
    }

    /// The word goes in as the engine chose: if its dictionary entry decided that, the input
    /// menu lists it among the words the dictionary changed.
    private func noteRemembered(as language: Language) {
        guard pinned == nil else { return }
        let decision = decide(partial: false)
        guard decision.language == language, let keys = decision.rememberedKeys, let count = decision.remembered else { return }
        engine.noteApplied(keys: keys, text: String(decision.output.prefix(count)), language: language)
    }

    /// The word being typed ends as `language`: it goes in, or its conversion, kana forms or a
    /// shortcut's phrases start. A correction the user made to it is learned; otherwise it was
    /// typed again (a weak entry saying so stays) and, when its dictionary entry decided it, it
    /// is listed. Inside a URL or path it isn't a word: neither.
    func wordEnds(as language: Language, engineChoice: Language) {
        guard !inURLRun else { return }
        if forced != nil, forcedByUser {
            if !switchLearned { record(keys, as: language, engineChoice: engineChoice) }
        } else {
            engine.used(keys, as: language)
            noteRemembered(as: language)
        }
    }

    /// Decides the current word, learns an Esc override, and resets the buffer.
    func finishWord() -> (keys: String, text: String, language: Language, decided: Language, picked: Bool) {
        let (engineChoice, committedDecision) = committedDecision()
        let language = forced ?? pinned ?? engineChoice
        if language != .japanese { dropNMarker() }
        // "Back to kana" without the user's Esc, or a reading kept while deleting, isn't a
        // correction: report it as the engine's.
        let decided = (forced != nil && !forcedByUser) || (forced == nil && pinned != nil) ? language : engineChoice
        wordEnds(as: language, engineChoice: decided)
        let text: String
        switch language {
        case .japanese: text = committedJapanese()
        case .korean: text = hangul() ?? engine.render(keys, as: language)
        case .mixed: text = mixedReading(keys, decision: committedDecision, digitBefore: digitBefore)
        case .english: text = keys
        }
        liveSuppressed = false
        liveKept = nil
        noteBrackets(in: text)
        let word = (keys, text, language, decided, forced != nil && forcedByUser)
        pushSentenceLanguage(language)
        keys = ""
        forced = nil
        forcedByUser = false
        switchedKeys = nil
        switchLearned = false
        pinned = nil
        syllableStart = nil
        addedNMarker = false
        previewLanguage = nil
        enginePreview = nil
        return word
    }

    /// Takes the last kana off a Japanese phrase, as a Japanese IME does (かんこく → かんこ, not
    /// かんこk): the keys become a spelling of the shorter reading, keeping as much of what was
    /// typed as composes to it. A letter still waiting for its vowel goes alone (かんこk → かんこ),
    /// and so does anything in a phrase with English in it.
    func deleteKana() {
        let composed = RomajiComposer.compose(keys, partial: true)
        guard composed.pending.isEmpty, composed.strayLetters == 0, !composed.text.isEmpty else {
            keys.removeLast()
            return
        }
        keys = Self.keys(spelling: String(composed.text.dropLast()), from: keys) ?? String(keys.dropLast())
    }

    /// The longest start of `keys` that composes to a start of `kana`, followed by a spelling of
    /// the rest ("kya" for き is "ki"; "kitte" for きっ is "kiltu").
    static func keys(spelling kana: String, from keys: String) -> String? {
        let chars = Array(keys)
        for cut in stride(from: chars.count - 1, through: 0, by: -1) {
            let front = String(chars[..<cut])
            let composed = RomajiComposer.compose(front, partial: true)
            guard composed.pending.isEmpty, composed.strayLetters == 0, kana.hasPrefix(composed.text),
                  let rest = RomajiComposer.romaji(String(kana.dropFirst(composed.text.count))) else { continue }
            let respelled = RomajiComposer.compose(front + rest, partial: true)
            if respelled.pending.isEmpty, respelled.text == kana { return front + rest }
        }
        return nil
    }

    /// Korean as the system's 2-set input deletes it: jamo by jamo in the syllable being typed
    /// (한국 → 한구 → 한ㄱ → 한), then whole syllables, which it had already committed (한 → nothing).
    func deleteJamoOrSyllable() {
        let chars = Array(keys)
        if syllableStart == nil {
            guard let units = HangulComposer.compose(keys: keys)?.units else { keys.removeLast(); return }
            syllableStart = Self.cut(chars, before: Array(units.dropLast()))
        }
        if syllableStart! < chars.count {
            keys.removeLast()
            return
        }
        // Nothing left being typed: a whole committed syllable goes.
        guard let units = HangulComposer.compose(keys: keys)?.units else { keys.removeLast(); return }
        let cut = Self.cut(chars, before: Array(units.dropLast()))
        keys = String(chars[..<cut])
        syllableStart = cut
    }

    /// Where the keys of the last syllable start: the longest front that makes `earlier` alone.
    /// No front at all makes nothing, whatever the layout: 3-set composes no keys as nil, not as
    /// no units, and the first syllable cut after its first key (안 → 아, then ㄴ made 아ㄴ).
    static func cut(_ chars: [Character], before earlier: [HangulComposer.Unit]) -> Int {
        stride(from: chars.count - 1, through: 0, by: -1).first {
            $0 == 0 ? earlier.isEmpty : HangulComposer.compose(keys: String(chars[..<$0]))?.units == earlier
        } ?? chars.count - 1
    }

    /// The word as Hangul, with the syllable being typed kept apart from those before it
    /// after a Delete (`syllableStart`).
    func hangul() -> String? {
        guard let start = syllableStart, start > 0, start < keys.count else { return HangulComposer.compose(keys: keys)?.text }
        let chars = Array(keys)
        guard let front = HangulComposer.compose(keys: String(chars[..<start])),
              let back = HangulComposer.compose(keys: String(chars[start...])) else { return nil }
        return front.text + back.text
    }

    func dropNMarker() {
        if addedNMarker, keys.hasSuffix("'") { keys.removeLast() }
        addedNMarker = false
    }

    /// A reading a switch key picked, then more keys typed onto it: the pick is learned now, for the
    /// keys it was picked on (so → English, then rk: so, not sork). The word goes on as forced, and
    /// isn't learned again when it ends, unless a switch key changes it again on the way.
    func learnSwitchBeforeMore() {
        defer { switchedKeys = nil }
        guard let switched = switchedKeys, switched == keys, let language = forced, forcedByUser, !inURLRun else { return }
        record(keys, as: language, engineChoice: committedLanguage())
        switchLearned = true
    }

    func record(_ keys: String, as language: Language, engineChoice: Language) {
        if let last = lastRecorded, last.keys == keys, last.language == language { return }
        lastRecorded = (keys, language)
        if let learning = engine.learn(keys, as: language, engineChoice: engineChoice, korean: koreanEnabled, japanese: japaneseEnabled) {
            learned = Learned(text: committedReading(keys, as: language), language: language, learning: learning)
        }
    }

    /// Replaces a just-committed word with its next rendering, but only if the caret
    /// still sits right after it and the text there is what we inserted.
    /// Whether the keys have a split reading to cycle to: the engine's (x에, hello월드), which the
    /// particle split alone doesn't find.
    func engineSplits(_ keys: String, digitBefore: Bool = false) -> Bool {
        digitBefore ? mixedReading(keys, digitBefore: true) != keys : engine.render(keys, as: .mixed) != keys
    }

    /// Replaces a committed word and its boundary with their next reading. Returns the updated
    /// word, or nil if the caret is not immediately after it or the field no longer matches.
    func cycle(_ commit: Committed, client: TextClient) -> Committed? {
        let range = NSRange(location: commit.location, length: (commit.text as NSString).length)
        let cursor = client.selectedRange()
        guard isCaret(cursor, rightAfter: range),
              client.text(in: range) == commit.text else { return nil }

        let language = commit.kanaFirst ? commit.language
            : commit.language.next(for: commit.keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: engineSplits(commit.keys, digitBefore: commit.digitBefore))
        // Back to the reading it went in as: what went in, a kanji Return confirmed with live conversion too.
        let text = language == commit.committedAs && !commit.kanaFirst ? commit.firstText ?? committedReading(commit.keys, as: language, digitBefore: commit.digitBefore) + commit.boundary(in: language)
                                                  : committedReading(commit.keys, as: language, digitBefore: commit.digitBefore) + commit.boundary(in: language)
        client.insertText(text, replacing: range)
        if runText.hasSuffix(commit.text) { runText = String(runText.dropLast(commit.text.count)) + text }
        if commit.inLine == nil { replaceLastSentenceLanguage(language) }
        var changed = Committed(keys: commit.keys, decided: commit.decided, committedAs: commit.committedAs,
                                language: language, text: text, boundary: commit.boundary, location: commit.location,
                                previous: commit.previous, learns: commit.learns, typedBoundary: commit.typedBoundary,
                                guessed: language == commit.committedAs ? commit.fixedTo : nil, fixedTo: commit.fixedTo,
                                digitBefore: commit.digitBefore)
        changed.inLine = commit.inLine
        changed.firstText = commit.firstText ?? commit.text
        return changed
    }

    func closeFlipWindow() {
        guessing = nil // a guess listed stays as it is shown
        guesses = nil
        if let pending = lastCommit { finalize(pending) }
        lastCommit = nil
    }

    /// The undo window closed: learn where the word ended up (once, not every reading Esc
    /// passed through on the way). Retains the word for later fixes, updating its entry and shifting
    /// later entries when it was switched in place; otherwise retains at most `recentLimit` words.
    func finalize(_ commit: Committed) {
        learnLeft(commit)
        if let line = commit.inLine {
            // Switched where it is: the entry takes the new word, with its own space, and the words
            // after it move by the difference.
            guard recent.indices.contains(line.index) else { return }
            let old = recent[line.index], delta = utf16(commit.text) - line.length
            recent[line.index] = Committed(keys: old.keys, decided: old.decided, committedAs: commit.language,
                                           language: commit.language, text: commit.text + old.boundary,
                                           boundary: old.boundary, location: old.location, previous: old.previous,
                                           learns: old.learns, typedBoundary: old.typedBoundary,
                                           guessed: commit.guessed, fixedTo: old.fixedTo,
                                           picked: old.picked || commit.firstText != nil, digitBefore: old.digitBefore)
            for i in recent.indices where i > line.index { recent[i] = recent[i].moved(by: delta) }
            return
        }
        // A field that doesn't say where the word is: it can't be found again to fix.
        guard commit.location != NSNotFound else { return }
        forgetRecent(from: commit.location) // what was there or after it has moved (typed over, typed before)
        recent.append(commit)
        if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
    }
}
