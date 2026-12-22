import Foundation

extension InputSession {
    // MARK: - Japanese conversion

    /// A symbol typed as its own Japanese word, shown full-width (or as the 「」・ a Japanese IME types).
    /// With `range`, it takes the place of what the app typed there, in one step: an empty
    /// insertText to delete it first is dropped on the way to the app (1 became 1１). Nor can the
    /// result be checked: the app answers markedRange before it has applied the change.
    func startSymbol(_ symbol: String, _ client: TextClient, replacing range: NSRange? = nil) {
        lastRecorded = nil
        liveSuppressed = false
        liveKept = nil
        keys = symbol
        forced = .japanese
        forcedByUser = false
        guard let range else { return updatePreview(client) }
        previewLanguage = .japanese
        client.setMarkedText(japaneseDisplay(), replacing: range)
    }

    /// Keeps `passedRun` up to date with a key the app is about to type.
    func notePassed(_ ch: Character, _ client: TextClient) {
        let cursor = client.selectedRange()
        guard japaneseEnabled, policy.fullWidth, ch.isASCII, ch.isNumber || RomajiComposer.symbols[ch] != nil,
              cursor.location != NSNotFound, cursor.length == 0 else {
            passedRun = nil
            return
        }
        if let run = passedRun, run.location + (run.text as NSString).length == cursor.location {
            passedRun = (run.text + String(ch), run.location)
        } else {
            passedRun = (String(ch), cursor.location)
        }
    }

    /// The range of `passedRun` when it is still in the text, unchanged, ending at `end`.
    func passedRunRange(endingAt end: Int, _ client: TextClient) -> NSRange? {
        guard let run = passedRun else { return nil }
        let range = NSRange(location: run.location, length: (run.text as NSString).length)
        guard NSMaxRange(range) == end, client.text(in: range) == run.text else { return nil }
        return range
    }

    /// The digits and symbols just typed, and where they are, when the caret is right after them.
    func passedRunBeforeCaret(_ client: TextClient) -> (text: String, range: NSRange)? {
        let cursor = client.selectedRange()
        guard japaneseEnabled, conversion == nil, let run = passedRun, cursor.location != NSNotFound, cursor.length == 0,
              let range = passedRunRange(endingAt: cursor.location, client) else { return nil }
        return (run.text, range)
    }

    static let closing: [Character: Character] = [")": "（", "]": "「", "}": "｛"]
    private static let pairs: [Character: Character] = ["）": "（", "」": "「", "｝": "｛", "』": "『", "】": "【"]

    func closesFullWidth(_ ch: Character) -> Bool {
        guard let opener = Self.closing[ch] else { return false }
        return openBrackets.last == opener
    }

    /// Keeps `openBrackets` up to date with text going in.
    func noteBrackets(in text: String) {
        for ch in text {
            if Self.pairs.values.contains(ch) {
                openBrackets.append(ch)
            } else if let opener = Self.pairs[ch], openBrackets.last == opener {
                openBrackets.removeLast()
            }
        }
    }

    /// Whether a symbol typed after the current word continues a Japanese phrase.
    /// Sentence punctuation (、。？！) never changes the word's language: it joins only a
    /// word already read as Japanese ("hello." and "dho?" = 왜? stay what they were).
    /// The in-word marks ー and ' may also turn an English-looking start into Japanese
    /// ("ra" → "ra-" → らー), but never take a word away from Korean.
    /// A digit, `-` or `_` typed into a word shown as English or Korean stays in it rather than
    /// committing it, so k8s, utf-8 and 안녕1 are one word to the switch key (ㅕㅅㄹ-8 goes back to
    /// utf-8 whole). So does a single letter shown as a jamo (h2o, l10n: not ㅗ2お). Not in Japanese,
    /// whose marks are its own (`belongsToJapanesePhrase`), nor on 3-set, whose digit keys are jamo.
    func keepsInWord(_ ch: Character) -> Bool {
        guard SplittingEngine.joinsWord(ch), !typesSebeolsik, keys.first?.isLetter == true else { return false }
        if keys.count == 1, forced == nil { return true }
        switch forced ?? pinned ?? previewLanguage {
        case .english?, .korean?, .mixed?: return true
        // Kana with a letter still waiting for its vowel (env: えんv) is no Japanese phrase to keep
        // the mark in (`belongsToJapanesePhrase` took those), so the word goes on too.
        case .japanese?: return forced == nil && !["", "n"].contains(RomajiComposer.compose(keys, partial: true).pending.lowercased())
        case nil: return false
        }
    }

    func belongsToJapanesePhrase(_ ch: Character) -> Bool {
        if ch.isASCII, ch.isNumber {
            guard digitsFullWidth else { return false }
            return forced == .japanese || (forced == nil && previewLanguage == .japanese
                                           && ["", "n"].contains(RomajiComposer.compose(keys, partial: true).pending.lowercased()))
        }
        guard JapaneseModel.inPhraseSymbols.contains(ch) else { return false }
        if forced == .japanese { return true }
        // On the way to a Japanese text replacement shortcut with a symbol in it: gu- is ぐー,
        // even though gu alone read as 혀.
        if japaneseEnabled, forced == nil, case let kana = RomajiComposer.compose(keys + String(ch), partial: true),
           kana.isClean, replacements.keys.contains(where: { $0.hasPrefix(kana.text) }) {
            return true
        }
        // A letter still waiting for its vowel says the word may not be Japanese after all
        // (baz) is baz), not ばz）); a final n is ん (nihon. is にほん。).
        if previewLanguage == .japanese {
            let kana = RomajiComposer.compose(keys, partial: true)
            return ch == "-" || ch == "'" || ["", "n"].contains(kana.pending.lowercased()) || zMarkJoins(ch, kana)
        }
        // An English word before the mark keeps it English (to-do, co-op); ra-men isn't one.
        guard forced == nil, ch == "-" || ch == "'", previewLanguage == .english,
              !EnglishModel.shared.isKnownWord(keys),
              RomajiComposer.compose(keys, partial: true).strayLetters == 0 else { return false }
        let context = DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, partial: true, app: app, japanese: japaneseEnabled, korean: koreanEnabled)
        return engine.decide(keys + String(ch), context: context).language == .japanese
    }

    /// With `zSymbols` on, the z waiting for its vowel and a mark key are one more mark (z. …,
    /// z[ 『), as in Google's Japanese input: only where the keys before the z are Japanese as a
    /// finished word here, of `zMarkMinimumMorae` beats or more (desuz. です…). A preview isn't
    /// enough: chez. aziz. after nothing or English read as kana while typed, and end English.
    private func zMarkJoins(_ ch: Character, _ kana: RomajiComposer.Result) -> Bool {
        guard RomajiComposer.zSymbolsOn, kana.pending.lowercased() == "z",
              RomajiComposer.compose(keys + String(ch), partial: true).isClean else { return false }
        let front = String(keys.dropLast())
        let composed = RomajiComposer.compose(front)
        guard composed.strayLetters == 0, composed.morae >= Self.zMarkMinimumMorae else { return false }
        let context = DecisionContext(previousLanguage: previousLanguage, earlierLanguage: earlierLanguage, partial: false, app: app, japanese: japaneseEnabled, korean: koreanEnabled)
        return engine.decide(front, context: context).language == .japanese
    }

    /// The beats a phrase needs before z and a mark key type a mark: one is too short to tell
    /// from an English word (ちゃ of chaz.).
    static let zMarkMinimumMorae = 2

    /// The Korean or Japanese reading of the keys that is a text replacement shortcut (주소, ㅈㅅ,
    /// よろ), unless the user taught Araso otherwise for these keys. English shortcuts are left
    /// to the engine: "go" may be one, and still be ご in a Japanese sentence.
    func shortcutReading(partial: Bool) -> (language: Language, text: String)? {
        guard !replacements.isEmpty, !keys.isEmpty else { return nil }
        // One remembered as Korean is no reading with Korean off, as in `DictionaryEngine.decide`.
        let remembered = engine.rememberedLanguage(keys, app: app)
        guard remembered == nil || (!koreanEnabled && (remembered == .korean || remembered == .mixed)) else { return nil }
        if koreanEnabled, let hangul = hangul(), replacements[hangul] != nil { return (.korean, hangul) }
        if japaneseEnabled {
            let kana = RomajiComposer.compose(keys, partial: partial)
            if kana.isClean, replacements[kana.text] != nil { return (.japanese, kana.text) }
        }
        return nil
    }

    /// Kana for the keys, with any English words inside the phrase kept as typed.
    func japaneseReading(partial: Bool) -> String {
        // An English word with a particle (redde → redで) even when every key also makes kana,
        // as the engine split it; a reading the user picked by hand stays kana (れっで).
        if !(forced == .japanese && forcedByUser), let (word, particle) = segmenter?.englishWithParticle(keys) {
            return word + particle
        }
        if !partial {
            // Letters still waiting for their vowel when the phrase ends go in as shown
            // (watashihag → わたしはg, not わたしhag); only n becomes ん.
            let typed = RomajiComposer.compose(keys, partial: true)
            if typed.strayLetters == 0, !typed.pending.isEmpty { return RomajiComposer.compose(keys, partial: false).text }
            if let segments = segmenter?.segment(keys) { return JapaneseSegmenter.text(segments) }
        }
        // While typing, a consonant at the end is just waiting for its vowel (watashihag → わたしはg),
        // not a stray letter to split an English word ("hag") out of.
        if partial, RomajiComposer.compose(keys, partial: true).strayLetters > 0, let segments = segmenter?.segment(keys) {
            // While typing, the last segment may still be growing; keep its pending letters visible.
            return JapaneseSegmenter.text(segments.dropLast()) + {
                if case .japanese(let k, _) = segments.last! { return RomajiComposer.compose(k, partial: true).text }
                return JapaneseSegmenter.text([segments.last!])
            }()
        }
        return RomajiComposer.compose(keys, partial: partial).text
    }

    // MARK: - Live conversion

    var isLive: Bool { liveConversion && !liveSuppressed && converter != nil }

    /// The top candidate covering all of `kana` (cached: the preview asks on every key).
    private func liveCandidate(for kana: String) -> ConversionCandidate? {
        if let cached = liveCache, cached.kana == kana { return cached.candidate }
        var candidate = conversionCandidates(for: kana).first { $0.kanaCount == kana.count && !$0.isPrediction }
        // A short reading only turns into kanji (私, 今日), not into katakana mid-word
        // (と → ト, こんに → コンに): those flicker while the phrase is still being typed.
        if kana.count <= 3, let c = candidate, !c.text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            candidate = nil
        }
        liveCache = (kana, candidate)
        return candidate
    }

    /// The Japanese phrase as shown while typing: kana, or with live conversion the top
    /// candidate followed by letters still waiting for their vowel (今日はいい天気でs).
    func japaneseDisplay() -> String {
        let reading = japaneseReading(partial: true)
        guard isLive, let (kana, pending) = liveReading() else { return reading }
        if let kept = keptOnScreen(kana) { return kept + pending }
        guard !kana.isEmpty, let candidate = liveCandidate(for: kana) else { return reading }
        return candidate.text + pending
    }

    /// The phrase's reading without the letters still waiting for their vowel, and those letters.
    private func liveReading() -> (kana: String, pending: String)? {
        let reading = japaneseReading(partial: true)
        let pending = RomajiComposer.compose(keys, partial: true).pending
        guard reading.hasSuffix(pending) else { return nil }
        return (String(reading.dropLast(pending.count)), pending)
    }

    /// What Delete left of a live-converted `kana` on screen (`liveKept`), if that is still it.
    private func keptOnScreen(_ kana: String) -> String? {
        guard let kept = liveKept, kept.reading == kana else { return nil }
        return kept.prefix + kana.dropFirst(kept.prefixLength)
    }

    /// Delete with live conversion, as macOS's: the last clause on screen goes back to kana, less
    /// its last kana (今日はいい天気 → 今日はいいてん, 漢字k → かんじ), the clauses before it stay
    /// as they were shown, and further Deletes take kana off the end. `deleteKeys` takes the kana
    /// off the keys; `shown` is a conversion on screen instead of live conversion's.
    func deleteLive(shown: (text: String, kana: String)? = nil, _ deleteKeys: () -> Void) {
        guard let (typed, _) = liveReading() else { return deleteKeys() }
        let kana = shown?.kana ?? typed
        var (prefix, length): (String, Int)
        if let shown {
            (prefix, length) = (shown.text, kana.count)
        } else if let kept = liveKept, kept.reading == kana {
            (prefix, length) = (kept.prefix, kept.prefixLength)
        } else if !kana.isEmpty, let candidate = liveCandidate(for: kana) {
            (prefix, length) = (candidate.text, kana.count)
        } else {
            (prefix, length) = ("", 0)
        }
        deleteKeys()
        let after = liveReading()?.kana ?? ""
        // Nothing shown as kana after the conversion: this Delete reaches its last clause.
        if length >= kana.count || after.count < length {
            repeat {
                (prefix, length) = Self.dropLastClause(prefix, reading: String(kana.prefix(length)))
            } while after.count < length
        }
        liveKept = after.isEmpty ? nil : (prefix, length, after)
    }

    /// The clauses before the last of `text`, a conversion of `reading`, and how much of the
    /// reading they cover. The last clause is the last run of kanji (or katakana, or anything not
    /// typed as it shows) with the kana after it: 天気です in 今日はいい天気です. ("", 0) when
    /// there is nothing before it, or the text can't be matched to the reading.
    static func dropLastClause(_ text: String, reading: String) -> (String, Int) {
        let chars = Array(text)
        /// Kana and letters show as typed; anything else converted some of the reading.
        func literal(_ c: Character) -> Bool {
            c.isASCII || c.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) }
        }
        guard var start = chars.lastIndex(where: { !literal($0) }) else { return ("", 0) }
        while start > 0, !literal(chars[start - 1]) { start -= 1 }
        let prefix = Array(chars[..<start])
        let kana = Array(reading)
        // How much of the reading the prefix covers, its conversions as short as they can be
        // (今日 is きょう in きょうははこ, so 箱 is はこ); the last clause keeps at least one kana.
        func covered(_ p: Int, _ r: Int) -> Int? {
            guard p < prefix.count else { return r < kana.count ? r : nil }
            if literal(prefix[p]) {
                return r < kana.count && kana[r] == prefix[p] ? covered(p + 1, r + 1) : nil
            }
            var end = p
            while end < prefix.count, !literal(prefix[end]) { end += 1 }
            for r2 in stride(from: r + 1, through: kana.count, by: 1) {
                if let found = covered(end, r2) { return found }
            }
            return nil
        }
        guard !prefix.isEmpty, let length = covered(0, 0) else { return ("", 0) }
        return (String(prefix), length)
    }

    /// What a Japanese phrase commits as without the candidate window: the kana, or with
    /// live conversion the candidate that was on screen (which the converter learns).
    func committedJapanese() -> String {
        let reading = japaneseReading(partial: false)
        // Letters still waiting for their vowel follow the candidate, as japaneseDisplay shows
        // them (今日はいい天気でs, not a candidate for the whole reading with the s in it).
        let pending = RomajiComposer.compose(keys, partial: true).pending
        let kana = reading.hasSuffix(pending) ? String(reading.dropLast(pending.count)) : reading
        let letters = String(reading.dropFirst(kana.count))
        // What Delete left on screen goes in as shown; nothing was chosen to learn.
        if isLive, let kept = keptOnScreen(kana) { return kept + letters }
        guard isLive, !kana.isEmpty, let candidate = liveCandidate(for: kana) else { return reading }
        learnConversion(candidate, for: kana)
        return candidate.text + letters
    }

    /// The converter learns a candidate that went in. Not a text replacement's phrase: it would stay a
    /// candidate, written in plain text, after the user takes the replacement away.
    func learnConversion(_ candidate: ConversionCandidate, for kana: String) {
        guard !candidate.isReplacement else { return }
        converter?.learn(candidate, for: kana)
    }

    /// Puts `text` in place of the marked text. An empty insert never reaches a macOS text view, which
    /// would keep the marked text (`TextClient.dropsEmptyInserts`): it is cleared instead.
    private func replaceMarked(with text: String, _ client: TextClient) {
        if text.isEmpty { client.setMarkedText("") } else { client.insertText(text, replacing: nil) }
    }

    func startConversion(_ client: TextClient) {
        var kana = japaneseReading(partial: false)
        guard converter != nil, !kana.isEmpty else { return }
        // After a Delete live conversion shows the end as kana (へんかn), not a candidate: Space
        // shows the first one (変換), as macOS does.
        let kept = isLive ? liveReading().flatMap { keptOnScreen($0.kana) } : nil
        // Nor is one on screen with a letter waiting for its vowel: 変化n was へんか's, so Space on
        // henkan shows へんかん's first, 変換, as macOS does, not the one after it.
        let pendingShown = isLive && !(liveReading()?.pending.isEmpty ?? true)
        let userForced = forced == .japanese && forcedByUser
        wordEnds(as: .japanese, engineChoice: committedLanguage())
        // A number the app typed just before the phrase is part of it: 3ji is 3時, not 3 and 時
        // picked out of 地, 字, 自…
        let marked = client.markedRange()
        var prefixRange: NSRange?
        if marked.location != NSNotFound, let run = passedRun, run.text.last?.isNumber == true,
           run.text.allSatisfy({ Self.numberCharacters.contains($0) }),
           let range = passedRunRange(endingAt: marked.location, client) {
            prefixRange = NSRange(location: range.location, length: range.length + marked.length)
            kana = run.text + kana
        }
        let numberPrefix = prefixRange == nil ? "" : passedRun!.text
        passedRun = nil
        var candidates = conversionCandidates(for: kana)
        if !numberPrefix.isEmpty {
            // The number as it was typed (3時) before other widths and spellings (３時, 三時).
            candidates = candidates.filter { $0.text.hasPrefix(numberPrefix) } + candidates.filter { !$0.text.hasPrefix(numberPrefix) }
        }
        // Live conversion showed the phrase without the number, so no candidate is on screen yet.
        let live = isLive && numberPrefix.isEmpty && kept == nil && !pendingShown ? liveCandidate(for: kana) : nil
        if let phrases = replacements[kana], !phrases.isEmpty {
            // Text replacements come first, or right after the live candidate already on screen.
            let at = live.flatMap { candidates.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
            let added = phrases.map {
                var phrase = ConversionCandidate(text: $0, kanaCount: kana.count)
                phrase.isReplacement = true
                return phrase
            }
            candidates = Array(candidates[..<at]).filter { !phrases.contains($0.text) } + added
                + candidates[at...].filter { !phrases.contains($0.text) }
        }
        // Every other homophone the engine has follows, for the candidate window (しょう → 硝).
        let listed = Set(candidates.map(\.text))
        candidates += (converter?.moreCandidates(for: kana) ?? []).filter { !listed.contains($0.text) }
        guard !candidates.isEmpty else {
            commit(client: client)
            return
        }
        // With live conversion the top candidate is already on screen: Space shows the next one.
        var selected = 0
        if let live, let i = candidates.firstIndex(of: live), candidates.count > 1 {
            selected = (i + 1) % candidates.count
        } else if liveConversion, numberPrefix.isEmpty, candidates.count > 1, candidates[0].text == kana {
            // The kana is on screen (a short reading kept as kana, or brought back with Esc) and the
            // engine put it first (しょう): Space shows a conversion, 翔, as macOS does, not the kana again.
            selected = 1
        }
        liveSuppressed = false
        liveKept = nil
        conversion = Conversion(kana: kana, keys: keys, candidates: candidates, selected: selected, userForced: userForced,
                                numberPrefix: numberPrefix)
        keys = ""
        forced = nil
        forcedByUser = false
        pinned = nil
        syllableStart = nil
        enginePreview = nil
        showConversion(client, replacing: prefixRange) // with a prefix: the number, then the phrase
    }

    /// Space on a Korean or English text replacement shortcut entered more than once (ㅈㅅ for two
    /// phrases): the phrases are offered as a Japanese shortcut's are, oldest first, then the
    /// shortcut as typed. The app would replace it with one phrase only (AppKit keeps one per
    /// shortcut); with a single phrase it still does. False when the word isn't such a shortcut.
    func offerPhrases(_ client: TextClient) -> Bool {
        let language = currentLanguage()
        guard language == .korean || language == .english else { return false }
        dropNMarker()
        let shortcut = language == .korean ? hangul() ?? engine.render(keys, as: language) : engine.render(keys, as: language)
        guard let phrases = replacements[shortcut]?.filter({ $0 != shortcut }), phrases.count > 1 else { return false }
        let userForced = forced == language && forcedByUser
        wordEnds(as: language, engineChoice: committedLanguage())
        let candidates = (phrases + [shortcut]).map { ConversionCandidate(text: $0, kanaCount: shortcut.count) }
        conversion = Conversion(kana: shortcut, keys: keys, candidates: candidates, selected: 0, userForced: userForced,
                                language: language)
        passedRun = nil
        keys = ""
        forced = nil
        forcedByUser = false
        pinned = nil
        syllableStart = nil
        addedNMarker = false
        previewLanguage = nil
        enginePreview = nil
        showConversion(client)
        return true
    }

    /// The chosen phrase of a Korean or English shortcut, with the space that offered it.
    func commitPhrase(client: TextClient?) {
        guard let conversion else { return }
        let text = conversion.current.text + " "
        client?.insertText(text, replacing: nil)
        noteRun(text)
        noteBrackets(in: conversion.current.text)
        pushSentenceLanguage(conversion.language)
        self.conversion = nil
    }

    /// Shows the reading as katakana (or hiragana) as the selected "candidate": Return
    /// commits it, Space flips to the other form, typing on commits it and continues.
    func showKanaForms(_ katakanaFirst: Bool, kana: String? = nil, keys romaji: String? = nil,
                       committedClause: Bool = false, client: TextClient) {
        let kana = kana ?? japaneseReading(partial: false)
        let forms = [ConversionCandidate(text: RomajiComposer.katakana(kana), kanaCount: kana.count),
                     ConversionCandidate(text: kana, kanaCount: kana.count)]
        conversion = Conversion(kana: kana, keys: romaji ?? keys, candidates: katakanaFirst ? forms : forms.reversed(),
                                selected: 0, committedClause: committedClause)
        keys = ""
        forced = nil
        forcedByUser = false
        pinned = nil
        syllableStart = nil
        enginePreview = nil
        showConversion(client)
    }

    /// The conversion as the marked text, its selected clause marked as such.
    private func showConversion(_ client: TextClient, replacing range: NSRange? = nil) {
        guard let conversion else { return }
        client.setMarkedText(conversion.display, selectedClause: conversion.selectedClause, replacing: range)
    }

    /// The conversion with its first clause `step` kana shorter or longer (今日は|いいてんき):
    /// candidates for exactly that much of the reading, the rest shown as kana. A boundary
    /// never falls inside an English word (google). Nil when it can't move further.
    func resizeFirstClause(_ conversion: Conversion, by step: Int) -> Conversion? {
        guard converter != nil else { return nil }
        let reading = Array(conversion.kana)
        var length = conversion.current.kanaCount + step
        while (1..<reading.count).contains(length),
              reading[length - 1].isASCII, reading[length - 1].isLetter, reading[length].isASCII, reading[length].isLetter {
            length += step
        }
        guard (1...reading.count).contains(length), length != conversion.current.kanaCount else { return nil }
        let clause = String(reading[..<length])
        let candidates = conversionCandidates(for: clause).filter { $0.kanaCount == clause.count }
        guard !candidates.isEmpty else { return nil }
        return Conversion(kana: conversion.kana, keys: conversion.keys, candidates: candidates, selected: 0,
                          userForced: conversion.userForced, numberPrefix: conversion.numberPrefix,
                          committedClause: conversion.committedClause)
    }

    /// Handles candidate selection and Japanese clause resizing, including shifted arrows. Input
    /// that continues typing commits the conversion first. Returns whether the key was consumed.
    func handleConverting(_ key: Key, client: TextClient) -> Bool {
        guard var conversion else { return false }
        switch key {
        case .printable(" "), .down, .shiftSpace:
            conversion.selected = (conversion.selected + 1) % conversion.candidates.count
            self.conversion = conversion
            showConversion(client)
            return true

        case .up:
            conversion.selected = (conversion.selected + conversion.candidates.count - 1) % conversion.candidates.count
            self.conversion = conversion
            showConversion(client)
            return true

        case .left, .right, .shiftLeft, .shiftRight:
            let shorter = key == .left || key == .shiftLeft
            if conversion.language == .japanese, let resized = resizeFirstClause(conversion, by: shorter ? -1 : 1) {
                self.conversion = resized
                showConversion(client)
            }
            return true

        case .printable(let ch) where ch.isNumber:
            // The digits number the page on show.
            let start = conversion.selected / Conversion.pageSize * Conversion.pageSize
            if let n = ch.wholeNumberValue, n >= 1, start + n - 1 < conversion.candidates.count {
                choose(start + n - 1, client: client)
                return true
            }
            commit(client: client)
            return handle(key, client: client)

        case .enter:
            commitCandidate(client: client)
            return true

        case .katakana, .hiragana:
            guard conversion.language == .japanese else {
                commit(client: client) // a shortcut's phrase: ⌃K/⌃J stay the app's shortcuts
                return false
            }
            self.conversion = nil
            showKanaForms(key == .katakana, kana: conversion.kana, keys: conversion.keys,
                          committedClause: conversion.committedClause, client: client)
            return true

        case .escape, .cycle, .delete:
            self.conversion = nil
            guard conversion.language == .japanese else {
                // Back to the shortcut as typed; Space offers its phrases again.
                keys = conversion.keys
                forced = conversion.userForced ? conversion.language : nil
                forcedByUser = conversion.userForced
                updatePreview(client)
                return true
            }
            // Delete with live conversion off: the conversion on screen goes in less its last
            // character (変換 → 変), as in macOS's Japanese input.
            if key == .delete, !liveConversion {
                let text = String(conversion.display.dropLast())
                replaceMarked(with: text, client)
                noteRun(text)
                noteBrackets(in: text)
                if !text.isEmpty || conversion.committedClause { pushSentenceLanguage(.japanese) }
                return true
            }
            // "Back to kana" means kana, also with live conversion; Delete goes on with it.
            liveSuppressed = key != .delete
            // A number taken in from before the phrase goes back as it was typed.
            if !conversion.numberPrefix.isEmpty {
                client.insertText(conversion.numberPrefix, replacing: nil)
                noteRun(conversion.numberPrefix)
            }
            let kana = String(conversion.kana.dropFirst(conversion.numberPrefix.count))
            // Back to editing the romaji — when it still spells the reading. After part of a
            // phrase with English in it was committed it may not; keep the kana rather than lose it.
            guard JapaneseSegmenter.reading(of: conversion.keys, segmenter: segmenter) == kana else {
                let text = key == .delete ? String(kana.dropLast()) : kana
                replaceMarked(with: text, client)
                noteRun(text)
                if !text.isEmpty || conversion.committedClause { pushSentenceLanguage(.japanese) }
                return true
            }
            keys = conversion.keys
            syllableStart = nil
            if key == .delete {
                // With live conversion, as macOS's: typing the phrase again, its last clause back
                // to kana less the last one (今日はいい天気 → 今日はいいてん), the clauses before it as shown.
                forced = .japanese
                forcedByUser = conversion.userForced
                let shown = conversion.numberPrefix.isEmpty ? conversion.display : ""
                deleteLive(shown: (shown, kana), deleteKana)
                if keys.isEmpty { forced = nil; forcedByUser = false }
                updatePreview(client)
                return true
            }
            // A final "n" was shown as ん; keep it ("henkan" → "henkan'") instead of
            // letting it wait for a vowel again.
            if keys.hasSuffix("n"), !keys.hasSuffix("nn") { keys += "'"; addedNMarker = true }
            forced = .japanese
            forcedByUser = conversion.userForced
            updatePreview(client)
            return true

        case .letter, .printable:
            commit(client: client)
            return handle(key, client: client)

        case .other:
            commit(client: client)
            return false

        case .guess: // kana and kanji aren't guessed: nothing to do, and nothing for the app
            return true
        }
    }

    /// Commits the selected candidate; if it covers only the start of the reading,
    /// keeps converting the rest.
    func commitCandidate(client: TextClient) {
        if let conversion, conversion.language != .japanese { return commitPhrase(client: client) }
        guard let conversion, converter != nil else { return }
        let candidate = conversion.current
        learnConversion(candidate, for: conversion.kana)
        client.insertText(candidate.text, replacing: nil)
        noteRun(candidate.text)
        noteBrackets(in: candidate.text)
        let rest = String(conversion.kana.dropFirst(candidate.kanaCount))
        self.conversion = nil
        guard !rest.isEmpty else {
            pushSentenceLanguage(.japanese)
            return
        }
        let restKeys = Self.keys(conversion.keys, after: max(0, candidate.kanaCount - conversion.numberPrefix.count))
        let candidates = conversionCandidates(for: rest)
        if candidates.isEmpty {
            client.insertText(rest, replacing: nil)
            noteRun(rest)
            pushSentenceLanguage(.japanese)
        } else {
            // The rest is the engine's Japanese, not something the user corrected.
            self.conversion = Conversion(kana: rest, keys: restKeys, candidates: candidates, selected: 0,
                                         committedClause: true)
            showConversion(client)
        }
    }

    /// The converter's candidates, with a number kept as typed: a reading that is only a number
    /// offers itself (１２３) and its half-width form (123) first; otherwise the candidates that keep
    /// the digits come before those that spell them out (３月, 3月, then 三月; 東京都１, not 東京都一).
    func conversionCandidates(for kana: String) -> [ConversionCandidate] {
        let candidates = converter?.candidates(for: kana) ?? []
        let digits = Self.digits(of: kana)
        guard !digits.isEmpty else { return candidates }
        let whole = candidates.filter { $0.kanaCount == kana.count }
        var ordered = whole.filter { Self.digits(of: $0.text) == digits } + whole.filter { Self.digits(of: $0.text) != digits }
        if kana.allSatisfy({ Self.numberCharacters.contains($0) }) {
            ordered = [ConversionCandidate(text: kana, kanaCount: kana.count),
                       ConversionCandidate(text: Self.halfWidth(kana), kanaCount: kana.count)] + ordered
        }
        var shown = Set<String>()
        return (ordered + candidates.filter { $0.kanaCount != kana.count }).filter { shown.insert($0.text).inserted }
    }

    /// What a number reading is made of: digits and the punctuation inside numbers, either width.
    static let numberCharacters = Set("0123456789０１２３４５６７８９－．，／：-.,/:")

    /// The digits of `text` in order, as ASCII ("東京都１－２" → "12").
    static func digits(of text: String) -> String {
        String(halfWidth(text).filter { $0.isASCII && $0.isNumber })
    }

    /// Full-width ASCII (！ to ～) as ASCII.
    static func halfWidth(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map {
            (0xFF01...0xFF5E).contains($0.value) ? Unicode.Scalar($0.value - 0xFEE0)! : $0
        }))
    }

    /// The romaji left after the part that produced the first `kanaCount` kana: the
    /// shortest tail that composes to exactly the remaining kana ("kitte" after きっ is
    /// "te"; "konnnichiha" after こん is "nichiha").
    static func keys(_ keys: String, after kanaCount: Int) -> String {
        let chars = Array(keys)
        let rest = String(RomajiComposer.compose(keys).text.dropFirst(kanaCount))
        for i in stride(from: chars.count, through: 0, by: -1) where RomajiComposer.compose(String(chars[i...])).text == rest {
            return String(chars[i...])
        }
        return ""
    }
}
