import Foundation

extension InputSession {
    // MARK: - Fixing past words

    /// Words typed earlier in the line, fixed where they are: a switch key with the caret on one
    /// (anywhere in it, or right after its space) marks that word again, read the next way and drawn
    /// thick (the clause), and the words after it stay as they are. The switch key goes on cycling
    /// the clause; ←/→ make it a key shorter or longer, taking in the next word past the end of one
    /// (marked with it), and leaving the rest of a word to be read on its own when shorter
    /// (Araso|를); ⇧←/⇧→ move the clause's start inside its first word, the keys before it staying as
    /// they went in, so only the middle of a word changes; only the marked text is drawn again, the
    /// mark's place in the field stays. Return on a cut part settles it and goes on with the rest; Esc
    /// puts it back.
    /// Return or any other key confirms: the marked text goes in, then the rest of the line over
    /// itself, so the caret is at the end of the line again. A word ← gives back stays marked, as it
    /// is: the caret can't be put before text after it (`growMark`).
    public struct Fixing {
        struct Piece {
            let keys: String
            /// What Araso chose before any switch.
            let decided: Language
            /// The language the piece went in as, shown while it isn't in the clause.
            let language: Language
            let text: String
            let boundary: String
            let typedBoundary: String?
            let learns: Bool
            /// The word that was being typed (`startFixingTyped`): learned as a word finished with Space
            /// is, by whether a reading was chosen (`Fixing.chosen`), not by how it went in.
            var typed = false
            /// As the word's `Committed.guessed` and `fixedTo`: in its own language it reads as the guess
            /// (`text`), and a fix switched away from here is learned so it isn't made again.
            var guessed: String?
            var fixedTo: String?
            /// As the word's `Committed.digitBefore`.
            var digitBefore = false

            /// The piece in `language`: the guess it went in as in its own, else its keys' reading.
            func reading(as language: Language, _ keysReading: (String, Language) -> String) -> String {
                let own = keysReading(keys, language)
                guard language == self.language else { return own }
                return guessed != nil || capitalizedByTheApp(own, text) ? text : own
            }

            func boundary(in language: Language) -> String {
                language == .korean ? boundary : typedBoundary ?? boundary
            }
        }

        /// Where the marked text starts in the field.
        var start: Int
        /// The line from `start` as it was, to `end`.
        let original: String
        /// Where the line ended before the fix: the caret goes back there (moved by what changed).
        var end: Int
        /// What the marked text took the place of, put back by Esc.
        var markOriginal: String
        /// What the marked text shows now.
        var shown: String
        /// Index in `recent` of the first piece's word; the pieces follow it there.
        let firstEntry: Int
        /// The words of the line from the one fixed on, one after another.
        var pieces: [Piece]
        /// What follows the last piece to the end of the line, as it is: its space or symbol, and
        /// whatever Araso didn't type there.
        let trailing: String
        /// Text a Return settled from the front of the first piece (Araso, then 를 is fixed).
        var settled = ""
        /// How many pieces the clause takes in, from the first.
        var count = 1
        /// How many pieces the marked text takes in: the clause's, and any ← gave back since.
        var marked = 1
        /// The clause is the first piece's first `cut` keys; the rest is read on its own after it.
        var cut: Int?
        /// The clause starts this many keys into the first piece; those keys read as the piece went in.
        var lead = 0
        var language: Language
        /// The reading of a cut piece's rest.
        var restLanguage: Language?
        /// The clause leaves out part of its first word, which isn't a whole word then: nothing is learned.
        var partOfWord: Bool { cut != nil || lead > 0 }
        /// A word was cut: the pieces aren't whole words any more, so nothing is learned.
        var split = false
        /// A reading was chosen: with the switch key or a digit, or before the fix began on the word
        /// being typed.
        var chosen = false
        /// The clause as kanji conversion shows it (Space on a whole word read as Japanese): the
        /// clauses picked so far, then the session's `conversion`, which is for the rest of the reading.
        /// Nil while the clause is its keys' reading.
        var kanji: String?
        /// The clauses of that conversion already picked with Return or a digit.
        var picked = ""
        /// The last piece's space or symbol is marked with it: the word just committed, whose marked
        /// text had to take the place of everything up to the caret (`startFixingCommitted`).
        var lastBoundaryMarked = false
        /// A zero-width space put before the word at the field's start, to have the caret there
        /// (`takeAway`), and taken away when the fix ends (`removePlaceholder`); `start` and `end` count it.
        var placeholder = false
        /// Where the app said the marked text was right after the fix marked it at the caret, when
        /// that wasn't the fix's start but its length was right (`noteReportedMark`).
        var reportedMark: Int?
        /// The word just committed, as it went in before the switch key changed it: Esc puts it back,
        /// in the flip window again (`startFixingCommitted`, `caretMoved`).
        var revert: Committed?
        /// The word being typed, its keys: Esc goes back to typing it, read as before any switch
        /// (`startFixingTyped`).
        var typedKeys: String?
    }

    /// Starts fixing an unchanged recent word touched by the caret, marking it in its next reading.
    /// Contiguous unchanged words can be included with →. Returns false when the required text,
    /// alternate reading, or client support is unavailable. `asIs`: the word a switch key just changed,
    /// marked as it reads, learned when the fix is confirmed (`fixAfterArrow`), and `cut` by a key as
    /// ← does.
    func startFixing(_ cased: TextClient, asIs: Bool = false, cut: Bool = false) -> Bool {
        let client = Self.uncased(cased)
        guard conversion == nil, client.marksAnywhere, let (index, at) = touchedEntry(client) else { return false }
        let entry = recent[index]
        func piece(_ entry: Committed) -> Fixing.Piece {
            Fixing.Piece(keys: entry.keys, decided: entry.decided, language: entry.language,
                         text: String(entry.text.dropLast(entry.boundary.count)), boundary: entry.boundary,
                         typedBoundary: entry.typedBoundary, learns: entry.learns,
                         guessed: entry.guessed, fixedTo: entry.fixedTo, digitBefore: entry.digitBefore)
        }
        func intact(_ entry: Committed) -> Bool {
            client.text(in: NSRange(location: entry.location, length: utf16(entry.text))) == entry.text
        }
        let next = asIs ? entry.language
            : entry.language.next(for: entry.keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: engineSplits(entry.keys, digitBefore: entry.digitBefore))
        guard asIs || next != entry.language else { return false }
        // The words after it, while each follows the one before and is as it went in. Only when the
        // word's own space or symbol is as it went in too (`touchedEntry` checks the word alone, all a
        // text service sends up to the caret): a piece's boundary is written back as it was, while
        // the last piece's is `trailing`, the field's own.
        var pieces = [piece(entry)]
        var wordEnd = entry.location + utf16(pieces[0].text)
        var following = entry.location + utf16(entry.text)
        for later in intact(entry) ? Array(recent.dropFirst(index + 1)) : [] {
            guard later.location == following, intact(later) else { break }
            pieces.append(piece(later))
            wordEnd = later.location + utf16(pieces[pieces.count - 1].text)
            following = later.location + utf16(later.text)
        }
        // The line's end: past the last of them and anything typed after it, up to a line break.
        // Not where that end isn't known: the caret goes back there once the fix is in. The word is
        // switched where it is instead (`switchInPlace`).
        guard let after = readTrailing(client, from: wordEnd) else { return false }
        let end = max(at, wordEnd + utf16(after))
        guard let original = client.text(in: NSRange(location: entry.location, length: end - entry.location)),
              let trailing = client.text(in: NSRange(location: wordEnd, length: end - wordEnd)) else { return false }
        var fixing = Fixing(start: entry.location, original: original, end: end, markOriginal: "", shown: "",
                            firstEntry: index, pieces: pieces, trailing: trailing, language: next)
        if asIs {
            fixing.pieces[0].typed = true
            fixing.chosen = true
            if cut, entry.keys.count > 1 {
                fixing.cut = entry.keys.count - 1
                let cycle = clauseCycle(fixing)
                if !cycle.contains(fixing.language), let first = cycle.first { fixing.language = first }
            }
        }
        fixing.markOriginal = pieces[0].text + (boundaryMarked(fixing, 0) ? pieces[0].boundary(in: pieces[0].language) : "")
        let markEnd = entry.location + utf16(fixing.markOriginal)
        closeFlipWindow()
        if client.marksFromCaret, at != entry.location {
            // Marked text goes at the caret here, whatever range is named, while an insert that starts
            // or ends at the caret goes where it says. So: the rest of the word over itself (the caret
            // at its end), then the word gone with the character before it put back (the caret at the
            // word's start), then the word marked there, the caret at its end.
            if at < markEnd, let rest = client.text(in: NSRange(location: at, length: markEnd - at)) {
                client.insertText(rest, replacing: NSRange(location: at, length: markEnd - at))
            }
            takeAway(&fixing, to: markEnd, client)
            showFixing(&fixing, client)
            noteReportedMark(&fixing, client)
        } else {
            showFixing(&fixing, client, replacing: NSRange(location: entry.location, length: utf16(fixing.markOriginal)))
        }
        self.fixing = fixing
        return true
    }

    /// The fix's text from its start to `end`, the caret, taken away with the caret left at its start,
    /// where marked text then goes in a macOS text view: the character before it put back over it (an
    /// insert ending at the caret goes where it says). At the field's start, with no character before,
    /// an empty insert where it reaches the field (fcitx5's deletion), else a zero-width space
    /// (`Fixing.placeholder`), since an empty insert is dropped on the way to a macOS text view (Notes:
    /// the word stayed, and the marked text went in after it).
    private func takeAway(_ fixing: inout Fixing, to end: Int, _ client: TextClient) {
        if let before = characterBefore(fixing.start, client) {
            client.insertText(before.text, replacing: NSRange(location: before.range.location, length: end - before.range.location))
        } else if !client.dropsEmptyInserts {
            client.insertText("", replacing: NSRange(location: fixing.start, length: end - fixing.start))
        } else {
            client.insertText(Self.placeholder, replacing: NSRange(location: fixing.start, length: end - fixing.start))
            fixing.placeholder = true
            fixing.start += 1
            fixing.end += 1
        }
    }

    static let placeholder = "\u{200B}"

    /// The fix's zero-width space taken away once the fix is in or put back: the text from it to the
    /// caret put back without it, an insert ending at the caret going where it says. Left where the
    /// caret isn't after it or the text there isn't as expected.
    private func removePlaceholder(_ fixing: Fixing, _ client: TextClient) {
        guard fixing.placeholder else { return }
        let at = fixing.start - 1, caret = client.selectedRange()
        guard caret.location != NSNotFound, caret.length == 0, caret.location > at + 1,
              let text = client.text(in: NSRange(location: at, length: caret.location - at)),
              text.hasPrefix(Self.placeholder) else { return }
        client.insertText(String(text.dropFirst()), replacing: NSRange(location: at, length: caret.location - at))
    }

    /// The character just before `location` and where it is, if the field has one there.
    private func characterBefore(_ location: Int, _ client: TextClient) -> (text: String, range: NSRange)? {
        let from = max(0, location - 4)
        guard location > 0, let text = client.text(in: NSRange(location: from, length: location - from)),
              let last = text.last else { return nil }
        let length = utf16(String(last))
        return (String(last), NSRange(location: location - length, length: length))
    }

    /// A word of the line the caret is in or at the end of, switched where it is, as the word just
    /// committed is: the rest of the word put back over itself first, so the caret is at its end
    /// (an insert from the caret goes where it says, in macOS text views too), then the word in its
    /// next reading over the range up to the caret. No marked text, so no ←/→; the switch key goes
    /// on cycling it, and the next key closes it, learned as a switch right after a commit is.
    func switchInPlace(_ cased: TextClient) -> Bool {
        let client = Self.uncased(cased)
        let caret = client.selectedRange()
        guard conversion == nil, client.marksAnywhere, !recent.isEmpty, caret.location != NSNotFound,
              caret.length == 0 else { return false }
        let at = caret.location
        func word(_ entry: Committed) -> String { String(entry.text.dropLast(entry.boundary.count)) }
        guard let index = recent.lastIndex(where: { $0.location <= at && at <= $0.location + utf16(word($0)) })
        else { return false }
        let entry = recent[index], text = word(entry), end = entry.location + utf16(text)
        guard client.text(in: NSRange(location: entry.location, length: utf16(text))) == text else { return false }
        if at < end {
            let rest = (text as NSString).substring(from: at - entry.location)
            client.insertText(rest, replacing: NSRange(location: at, length: end - at))
        }
        var pending = Committed(keys: entry.keys, decided: entry.decided, committedAs: entry.language,
                                language: entry.language, text: text, boundary: "", location: entry.location,
                                previous: entry.previous, learns: entry.learns, digitBefore: entry.digitBefore)
        pending.inLine = (index, utf16(text))
        guard let changed = cycle(pending, client: client) else { return false }
        lastCommit = changed
        readings = readings(of: changed.keys, as: changed.language, decided: changed.decided, digitBefore: changed.digitBefore)
        readings?.numbered = true
        return true
    }

    /// The text after the UTF-16 offset `location` up to the end of its line (a line break, or where
    /// the field stops giving text), read `trailingLookAhead` units at a time. Nil where nothing there
    /// can be read, or the line goes on past `trailingLimit`: its end isn't known, and a piece of it
    /// mustn't be taken for it (the caret goes back to the line's end after a fix, so none starts).
    private func readTrailing(_ client: TextClient, from location: Int) -> String? {
        var line = "", at = location
        while utf16(line) < Self.trailingLimit {
            var piece: String?
            for length in stride(from: Self.trailingLookAhead, through: 0, by: -1) {
                if let text = client.text(in: NSRange(location: at, length: length)) { piece = text; break }
            }
            guard let piece else { return at == location ? nil : line }
            let upToBreak = String(piece.prefix { !$0.isNewline })
            line += upToBreak
            if upToBreak.count < piece.count || utf16(piece) < Self.trailingLookAhead { return line }
            at += utf16(piece)
        }
        return nil
    }

    /// How much of the line after the last word is read at a time, and in all (UTF-16 units).
    private static let trailingLookAhead = 64
    private static let trailingLimit = 4096

    /// The word being typed, for ⇧← or an arrow after a switch: it becomes the fix, marked as
    /// it is, and stops being typed (Return or a key puts it in, as a fix). Japanese too, as kana (a
    /// live candidate goes back to its kana): Space on it whole converts, as on the word just
    /// committed. Not a word in kanji conversion (the candidate window's), a held word, or one typed
    /// with Caps Lock (the fix writes to the field as it is).
    func startFixingTyped(_ client: TextClient) -> Bool {
        guard keys.count > 1, conversion == nil, heldBoundary == nil, !capsWord, client.marksAnywhere else { return false }
        let shown = forced ?? pinned ?? previewLanguage ?? decide(partial: true).language
        let marked = client.markedRange()
        guard marked.location != NSNotFound, marked.length > 0,
              let original = client.text(in: marked) ?? (utf16(shownWord) == marked.length ? shownWord : nil)
        else { return false }
        let piece = Fixing.Piece(keys: keys, decided: committedLanguage(), language: shown, text: original,
                                 boundary: "", typedBoundary: nil, learns: !inURLRun, typed: true, digitBefore: digitBefore)
        fixing = Fixing(start: marked.location, original: original, end: NSMaxRange(marked), markOriginal: original,
                        shown: original, firstEntry: recent.count, pieces: [piece], trailing: "", language: shown)
        fixing?.chosen = forced != nil && forcedByUser && !switchLearned // learned already, for the keys it was picked on
        fixing?.typedKeys = keys
        keys = ""
        forced = nil
        forcedByUser = false
        switchedKeys = nil
        switchLearned = false
        pinned = nil
        syllableStart = nil
        addedNMarker = false
        liveSuppressed = false
        liveKept = nil
        previewLanguage = nil
        enginePreview = nil
        return true
    }

    /// The word just committed, for an arrow right after a switch key changed it: it becomes the fix
    /// as it now reads, as the word being typed does (`startFixingTyped`), and is learned when the fix
    /// is confirmed, as that word is. Its space or symbol is marked with it (`lastBoundaryMarked`): the
    /// caret is after them, and what is taken away has to end at the caret, where an insert in a macOS
    /// text view goes where it says (`marksFromCaret`). There the word and its boundary go, the
    /// character before them put back (the caret at the word's start, or at the field's start as
    /// `takeAway` puts it there), and the marked text goes in at the caret.
    /// The line after it isn't read: the caret was typing there, and goes back there once the fix is in
    /// (Notes gives nothing for the empty range at the text's end, which `readTrailing` takes for an end
    /// not known). Not a word switched in place, or one typed with Caps Lock.
    func startFixingCommitted(_ commit: Committed, _ cased: TextClient, afterCaretMove: Bool = false) -> Bool {
        let client = Self.uncased(cased)
        let caret = client.selectedRange()
        let range = NSRange(location: commit.location, length: utf16(commit.text))
        guard conversion == nil, commit.inLine == nil, !capsWord, client.marksAnywhere,
              client.insertsRightAfterAnInsert || afterCaretMove,
              isCaret(caret, rightAfter: range), client.text(in: range) == commit.text
        else { return false }
        let piece = Fixing.Piece(keys: commit.keys, decided: commit.decided, language: commit.language,
                                 text: String(commit.text.dropLast(commit.boundary.count)), boundary: commit.boundary,
                                 typedBoundary: commit.typedBoundary, learns: commit.learns, typed: true,
                                 guessed: commit.guessed, fixedTo: commit.fixedTo, digitBefore: commit.digitBefore)
        forgetRecent(from: commit.location)
        // The boundary is marked only where a switch changes it (3-set's symbol) or where what is taken
        // away has to end at the caret (`marksFromCaret`).
        let marksBoundary = client.marksFromCaret || commit.typedBoundary != nil
        let marked = marksBoundary ? commit.text : piece.text
        var fixing = Fixing(start: range.location, original: commit.text, end: NSMaxRange(range),
                            markOriginal: marked, shown: marked, firstEntry: recent.count, pieces: [piece],
                            trailing: String(commit.text.dropFirst(marked.count)), language: commit.language)
        fixing.lastBoundaryMarked = marksBoundary
        fixing.chosen = true
        fixing.revert = commit.beforeSwitching
        if !marksBoundary {
            showFixing(&fixing, client, replacing: NSRange(location: range.location, length: utf16(marked)))
        } else if client.marksFromCaret {
            takeAway(&fixing, to: caret.location, client)
            showFixing(&fixing, client)
            noteReportedMark(&fixing, client)
        } else {
            showFixing(&fixing, client, replacing: range)
        }
        self.fixing = fixing
        return true
    }

    /// ←/→ right after a switch key changed the word just committed, which make it the fix, and ↑/↓
    /// and Return in the readings it listed: a text service that asks whether it wants a key before
    /// sending it (Windows' `test`) keeps them then.
    public func takesArrow(_ key: Key) -> Bool {
        if key == .up || key == .down || key == .enter { return readings != nil && conversion == nil }
        return (key == .left || key == .right || key == .shiftLeft || key == .shiftRight)
            && keys.isEmpty && conversion == nil && fixing == nil
            && lastCommit != nil && readings != nil
    }

    /// ← or → right after a switch key changed the word just committed, where the mark can't follow the
    /// switch key's insert at once (`insertsRightAfterAnInsert`): the word goes into `recent` as it now
    /// reads, not learned yet, and the app takes the arrow. Its ← puts the caret at the word's end, where
    /// `caretMoved` marks it as a switch key on it would (`startFixing`), the arrow's cut made; its →
    /// at the line's end leaves the caret where it was, where `caretMoved` marks the word whole.
    func deferFixing(_ commit: Committed, right: Bool, _ cased: TextClient) -> Bool {
        let client = Self.uncased(cased)
        let caret = client.selectedRange()
        let range = NSRange(location: commit.location, length: utf16(commit.text))
        guard conversion == nil, commit.inLine == nil, !capsWord, client.marksAnywhere, !client.insertsRightAfterAnInsert,
              isCaret(caret, rightAfter: range), client.text(in: range) == commit.text
        else { return false }
        finalize(Committed(keys: commit.keys, decided: commit.decided, committedAs: commit.language,
                           language: commit.language, text: commit.text, boundary: commit.boundary,
                           location: commit.location, previous: commit.previous, learns: commit.learns,
                           typedBoundary: commit.typedBoundary, picked: commit.picked || commit.firstText != nil,
                           digitBefore: commit.digitBefore))
        fixAfterArrow = (commit, right)
        return true
    }

    /// A reading picked from the strip, by a digit or a click: taken, and on as Return goes, as in the
    /// candidate window. A fix's clause settles (a cut's front, the rest the clause) or the fix is in;
    /// the word just committed reads that way, the list closed (←/→ then move the caret); the word
    /// being typed is confirmed reading that way.
    public func pickReading(_ language: Language, client cased: TextClient) {
        if var fixing, conversion == nil {
            let client = Self.uncased(cased)
            guard markLanded(fixing, client) else {
                self.fixing = nil
                return dropMisplacedMark(fixing, client)
            }
            pickInFixing(language, &fixing, client)
        } else if !keys.isEmpty, conversion == nil {
            pickTyped(language, client: cased)
        } else if keys.isEmpty, let pending = lastCommit {
            readings = nil
            lastCommit = nil
            if !pickCommitted(language, pending, client: cased) { lastCommit = pending }
        }
    }

    /// ↓ or ↑ in the readings a switch key listed: the next or the one before, as presses of the
    /// switch key leave it. At the list's end nothing changes and it stays up.
    /// Whether the readings a switch key listed are still of the word at the caret. A click with
    /// nothing marked tells the input method nothing, so the list of the word just committed can
    /// outlive the caret's place: ↑/↓ are then the app's, not presses of the switch key elsewhere.
    func listApplies(_ client: TextClient) -> Bool {
        if fixing != nil || !keys.isEmpty { return true }
        guard let commit = lastCommit else { return false }
        // A word switched in the line too: `switchInPlace` puts the caret at its end first.
        let caret = client.selectedRange()
        return isCaret(caret, rightAfter: NSRange(location: commit.location, length: utf16(commit.text)))
    }

    func stepReadings(_ listed: Readings, down: Bool, _ client: TextClient) -> Bool {
        let target = listed.selected + (down ? 1 : -1)
        guard listed.texts.indices.contains(target) else {
            readings = listed
            return true
        }
        // Until it is there, not a count of presses: with live conversion one goes to taking the kanji back
        // to the kana, which isn't a reading of the list.
        for _ in 0...listed.texts.count {
            _ = handle(.cycle, client: client)
            if readings?.selected == target { break }
        }
        return true
    }

    /// The word just committed switched to `language` as the switch key would, a press at a time;
    /// false (nothing kept) when the readings went round without it.
    func pickCommitted(_ language: Language, _ pending: Committed, client: TextClient) -> Bool {
        var current = pending
        while current.language != language, let changed = cycle(current, client: client),
              changed.language != pending.language {
            current = changed
        }
        guard current.language == language else { return false }
        lastCommit = current
        readings = nil
        return true
    }

    /// The word being typed read as `language`, as the switch key leaves it, and confirmed: a held
    /// word goes in with its boundary, any other only confirmed, as Return does (`confirmTyped`).
    func pickTyped(_ language: Language, client: TextClient) {
        forced = language
        pinned = nil
        forcedByUser = true
        switchLearned = false
        if language != .japanese { dropNMarker() }
        updatePreview(client)
        readings = nil
        if heldBoundary != nil || !confirmTyped(client) { commit(client: client) }
    }

    /// The word being typed only confirmed, the caret after it: the word just committed, with no
    /// boundary, so a switch key still changes it as after Space. False, nothing done, for a held
    /// word or where the field gives no place for it. Without `insert`, the word stays marked, for a
    /// guess to take its place. With `held`, a held word goes in too, with its boundary.
    func confirmTyped(_ client: TextClient, insert: Bool = true, held: Bool = false) -> Bool {
        let marked = client.markedRange()
        let location = marked.location != NSNotFound ? marked.location : client.selectedRange().location
        guard held || heldBoundary == nil, location != NSNotFound else { return false }
        let previous = previousLanguage
        passedRun = nil
        let boundary = heldBoundary.map(String.init) ?? "", typed = heldTyped.map(String.init)
        heldBoundary = nil
        let word = finishWord()
        let text = word.text + (word.language == .korean ? boundary : typed ?? boundary)
        if insert { client.insertText(text, replacing: nil) }
        noteRun(text)
        lastCommit = Committed(keys: word.keys, decided: word.decided, committedAs: word.language,
                               language: word.language, text: text, boundary: boundary,
                               location: location, previous: previous, learns: !inURLRun, typedBoundary: typed,
                               picked: word.picked, digitBefore: digitBefore)
        return true
    }

    /// A word `deferFixing` left for `caretMoved` that wasn't marked after all (another key came
    /// first, or the caret wasn't at its end): learned as the window closing would have.
    func learnUnmarked(_ commit: Committed) {
        learnLeft(commit)
    }

    /// What the window closing on `commit` teaches: a switch away from the reading it went in as, or
    /// away from a guess put in at its end (`fixedTo`), which is then learned as left even where that
    /// is the engine's own choice, so the keys aren't fixed again (a correction to Korean shown as
    /// one away from English, whichever the engine had). A guess left in place teaches nothing.
    func learnLeft(_ commit: Committed) {
        guard commit.learns, commit.guessed == nil else { return }
        if commit.fixedTo != nil {
            record(commit.keys, as: commit.language, engineChoice: commit.language == .korean ? .english : .korean)
        } else if commit.language != commit.committedAs {
            record(commit.keys, as: commit.language, engineChoice: commit.decided)
        }
    }

    /// Words the app gave a capital since they went in (macOS's automatic capitalization, as in Notes)
    /// are the words that went in, as they now read: every check against the field goes by `text`. Their
    /// keys stay as typed, a capital being another jamo on some keys. Asked when a switch key comes.
    func adoptAppCapitals(_ cased: TextClient) {
        let client = Self.uncased(cased)
        let words = (recent + (lastCommit.map { [$0] } ?? [])).filter { $0.location != NSNotFound }
        guard let start = words.map(\.location).min(), let end = words.map({ $0.location + utf16($0.text) }).max(),
              let line = client.text(in: NSRange(location: start, length: end - start)), utf16(line) == end - start
        else { return }
        func adopt(_ word: inout Committed) {
            guard word.location != NSNotFound else { return }
            let now = (line as NSString).substring(with: NSRange(location: word.location - start, length: utf16(word.text)))
            guard capitalizedByTheApp(word.text, now) else { return }
            if runText.hasSuffix(word.text) { runText = String(runText.dropLast(word.text.count)) + now }
            if word.firstText == word.text { word.firstText = now }
            word.text = now
        }
        for index in recent.indices { adopt(&recent[index]) }
        if var commit = lastCommit {
            adopt(&commit)
            lastCommit = commit
        }
    }

    /// An unchanged recent word containing the caret, including its start and end: its index in
    /// `recent` and the caret's UTF-16 offset. Clients without `marksFromCaret` also allow the caret
    /// immediately after the boundary. Nil for a selection, unreadable word, or no matching entry;
    /// a client that reads only up to the caret needs it at or after the word's end.
    private func touchedEntry(_ client: TextClient) -> (index: Int, caret: Int)? {
        let caret = client.selectedRange()
        guard !recent.isEmpty, caret.location != NSNotFound, caret.length == 0 else { return nil }
        let at = caret.location
        func wordEnd(_ entry: Committed) -> Int { entry.location + utf16(entry.text) - utf16(entry.boundary) }
        let inWord = recent.lastIndex(where: { $0.location <= at && at <= wordEnd($0) })
        let found = client.marksFromCaret ? inWord : inWord ?? recent.lastIndex(where: { $0.location + utf16($0.text) == at })
        guard let index = found else { return nil }
        // The word itself: a text service sends nothing after the caret, and a space is a space.
        let entry = recent[index], word = String(entry.text.dropLast(entry.boundary.count))
        guard client.text(in: NSRange(location: entry.location, length: utf16(word))) == word else { return nil }
        return (index, at)
    }

    /// The caret was moved by a key the app took (an arrow): a word `deferFixing` left for it is
    /// marked there. Nothing is listed for a word the caret merely comes to: the strip shows only
    /// for a switch key.
    public func caretMoved(client cased: TextClient) {
        if let (commit, right) = fixAfterArrow {
            fixAfterArrow = nil
            if paused { learnUnmarked(commit); return } // the pause key came between: no fix
            let at = recent.last.map { $0.location + utf16($0.text) - utf16($0.boundary) }
            let caret = Self.uncased(cased).selectedRange()
            // → at the line's end: the caret stayed past the word and its boundary, and both are marked
            // from there, as → makes the fix where that works at once (`startFixingCommitted`). With
            // text after it the app's → went into that text, where the caret can't be put back.
            if right {
                if keys.isEmpty, fixing == nil, recent.last?.location == commit.location,
                   caret == NSRange(location: commit.location + utf16(commit.text), length: 0),
                   startFixingCommitted(commit, cased, afterCaretMove: true) {
                    _ = handleFixing(.right, client: cased)
                    return
                }
                learnUnmarked(commit)
                return
            }
            // The app's ← put the caret at the word's end, or before its last character when it has
            // no boundary (confirmed with Return).
            let last = commit.boundary.isEmpty ? commit.text.last.map { utf16(String($0)) } ?? 0 : 0
            if keys.isEmpty, fixing == nil, recent.last?.location == commit.location,
               caret == NSRange(location: (at ?? NSNotFound) - last, length: 0),
               startFixing(cased, asIs: true, cut: true) {
                fixing?.revert = commit.beforeSwitching
                return
            }
            // Its boundary longer than one character (`world, `): the app's ← left the caret inside it.
            // The rest of it over itself puts the caret back at the end, and the word and its boundary
            // are marked from there, as the arrow does where that works at once (`startFixingCommitted`).
            let end = commit.location + utf16(commit.text)
            if keys.isEmpty, fixing == nil, recent.last?.location == commit.location, let at,
               caret.length == 0, caret.location > at, caret.location < end,
               Self.uncased(cased).text(in: NSRange(location: commit.location, length: end - commit.location)) == commit.text {
                let rest = NSRange(location: caret.location, length: end - caret.location)
                Self.uncased(cased).insertText((commit.text as NSString).substring(from: rest.location - commit.location),
                                               replacing: rest)
                if startFixingCommitted(commit, cased, afterCaretMove: true) {
                    _ = handleFixing(.left, client: cased)
                    return
                }
            }
            learnUnmarked(commit)
        }
    }

    /// Handles clause resizing, reading selection, confirmation, or cancellation of a fix. Other
    /// input confirms the fix and is handled again at the restored caret. A misplaced mark drops
    /// the fix and retries the key, except Delete is consumed. Returns whether the key was consumed.
    func handleFixing(_ key: Key, client cased: TextClient) -> Bool {
        guard var fixing else { return false }
        let client = Self.uncased(cased)
        guard markLanded(fixing, client) else {
            // The app didn't mark the line where it is: nothing of the fix is in the field, and writing
            // over the marked text would hit other text. Dropped; the key is handled as if it never began.
            self.fixing = nil
            conversion = nil
            dropMisplacedMark(fixing, client)
            if key == .delete { return true } // Delete was to put the word back: it is as it was
            return handle(key, client: cased)
        }
        if conversion != nil { return handleConvertingFix(key, &fixing, client: client, cased: cased) }
        if key == .printable(" "), fixing.language == .japanese, fixing.count == 1, !fixing.partOfWord,
           startConvertingFix(&fixing, client) {
            return true
        }
        if (key == .katakana || key == .hiragana), fixing.language == .japanese, fixing.count == 1, !fixing.partOfWord,
           showKanaFormsInFix(key == .katakana, &fixing, client) {
            return true
        }
        if key == .cycle || (key == .escape && policy.switchKeys.contains(.escape) && vimMode == nil) {
            let cycle = clauseCycle(fixing)
            if let index = cycle.firstIndex(of: fixing.language) {
                fixing.language = cycle[(index + 1) % cycle.count]
            } else if let first = cycle.first {
                fixing.language = first
            }
            fixing.chosen = true
            showFixing(&fixing, client)
            self.fixing = fixing
            return true
        }
        switch key {
        // At the end of what an arrow can do the key is kept and the fix is drawn again, its strip with it.
        case .left:
            let keys = fixing.pieces[0].keys
            if fixing.cut == nil, fixing.count > 1 {
                fixing.count -= 1
            } else {
                guard let cut = (fixing.lead + 1..<(fixing.cut ?? keys.count)).last(where: { cutKeepsTheWord(fixing, $0) })
                else { break }
                fixing.cut = cut
            }
            keepAReadingOfTheClause(&fixing)

        case .shiftLeft:
            guard let lead = (0..<fixing.lead).last(where: { leadKeepsTheWord(fixing, $0) }) else { break }
            fixing.lead = lead
            keepAReadingOfTheClause(&fixing)

        case .shiftRight:
            let keys = fixing.pieces[0].keys
            guard let lead = (fixing.lead + 1..<(fixing.cut ?? keys.count)).first(where: { leadKeepsTheWord(fixing, $0) })
            else { break }
            fixing.lead = lead
            // A cut made with the start at the word's own may leave a rest that isn't the word's end.
            if let cut = fixing.cut, !cutKeepsTheWord(fixing, cut) {
                fixing.cut = (cut + 1..<keys.count).first { cutKeepsTheWord(fixing, $0) }
            }
            keepAReadingOfTheClause(&fixing)

        case .right:
            if let cut = fixing.cut {
                fixing.cut = (cut + 1..<fixing.pieces[0].keys.count).first { cutKeepsTheWord(fixing, $0) }
            } else if fixing.count < fixing.pieces.count,
                      fixing.pieces[fixing.count].language.cycle(for: fixing.pieces[fixing.count].keys,
                                                                 japanese: japaneseEnabled, korean: koreanEnabled, splits: false)
                          .contains(fixing.language) {
                fixing.count += 1
                if fixing.count > fixing.marked {
                    guard growMark(&fixing, client) else { fixing.count -= 1; break }
                    self.fixing = fixing
                    return true
                }
            }

        case .printable(let ch) where ch.isNumber:
            // A digit picks that reading of the clause and goes on as Return does, as in the candidate
            // window: a cut's front settles, the rest the clause; else the fix is in. Past the list it
            // confirms, and the app types it.
            let cycle = clauseCycle(fixing)
            guard let n = ch.wholeNumberValue, n >= 1, n <= cycle.count else {
                confirmFixing(client: client)
                return handle(key, client: cased)
            }
            pickInFixing(cycle[n - 1], &fixing, client)
            return true

        case .enter where fixing.cut != nil:
            settleCut(&fixing)

        case .enter:
            confirmFixing(client: client)
            return true

        case .escape, .delete:
            // Delete too: the app's Delete would take the last character of the marked text. Back to
            // before anything was touched: the word being typed is typed again, read as Araso reads it;
            // the word just committed goes back to how it went in, in the flip window again; a word
            // further back to what it was.
            self.fixing = nil
            if let typed = fixing.typedKeys {
                keys = typed
                updatePreview(client)
                return true
            }
            var undo = fixing.markOriginal
            if let before = fixing.revert {
                undo = fixing.lastBoundaryMarked ? before.text
                    : String(before.text.dropLast(before.boundary(in: before.language).count))
            }
            client.insertText(undo, replacing: nil)
            caretToLineEnd(fixing, client, delta: utf16(undo) - utf16(fixing.markOriginal))
            removePlaceholder(fixing, client)
            resetRun()
            if let before = fixing.revert {
                forgetRecent(from: before.location)
                lastCommit = before
                replaceLastSentenceLanguage(before.language)
            }
            return true

        default:
            // Confirmed, and the key is typed at the end of the line as usual.
            confirmFixing(client: client)
            return handle(key, client: cased)
        }
        showFixing(&fixing, client)
        self.fixing = fixing
        return true
    }

    /// The clause read as `language`, picked from the strip: a cut's front settles and the rest is the
    /// clause, else the fix is in.
    private func pickInFixing(_ language: Language, _ fixing: inout Fixing, _ client: TextClient) {
        fixing.language = language
        fixing.chosen = true
        guard fixing.cut != nil else {
            self.fixing = fixing
            return confirmFixing(client: client)
        }
        fixing.restLanguage = nil // the rest read after the reading picked, as a switch key shows it
        settleCut(&fixing)
        showFixing(&fixing, client)
        self.fixing = fixing
    }

    /// A clause of other keys may not have the reading it had (a split, or Korean on stray keys).
    private func keepAReadingOfTheClause(_ fixing: inout Fixing) {
        let cycle = clauseCycle(fixing)
        if !cycle.contains(fixing.language), let first = cycle.first { fixing.language = first }
    }

    /// A cut's front settled as it reads; the rest of the word becomes the clause.
    private func settleCut(_ fixing: inout Fixing) {
        guard let cut = fixing.cut else { return }
        let piece = fixing.pieces[0]
        let rest = String(piece.keys.dropFirst(cut))
        let language = fixing.restLanguage ?? restLanguage(fixing, rest)
        fixing.settled += leadReading(fixing, fixing.lead) + committedReading(clauseKeys(fixing), as: fixing.language, digitBefore: clauseAfterDigit(fixing))
        fixing.pieces[0] = Fixing.Piece(keys: rest, decided: language, language: language,
                                        text: committedReading(rest, as: language, digitBefore: afterDigit(fixing, at: cut)), boundary: piece.boundary,
                                        typedBoundary: piece.typedBoundary, learns: false, digitBefore: afterDigit(fixing, at: cut))
        fixing.cut = nil
        fixing.lead = 0
        fixing.count = 1
        fixing.restLanguage = nil
        fixing.language = language
        fixing.split = true
    }

    /// Space on a whole word fixed as Japanese: its reading converted to kanji as a word being typed
    /// is, the candidates in the session's `conversion` and shown in the clause's place (`kanji`).
    /// False, Space confirming the fix as before, where there is nothing to convert with.
    private func startConvertingFix(_ fixing: inout Fixing, _ client: TextClient) -> Bool {
        guard converter != nil, let piece = fixing.pieces.first else { return false }
        let kana = committedReading(piece.keys, as: .japanese)
        guard !kana.isEmpty else { return false }
        var candidates = conversionCandidates(for: kana)
        let listed = Set(candidates.map(\.text))
        candidates += (converter?.moreCandidates(for: kana) ?? []).filter { !listed.contains($0.text) }
        guard !candidates.isEmpty else { return false }
        // The kana is on screen already: Space shows a conversion, as for a word being typed.
        let selected = candidates.count > 1 && candidates[0].text == kana ? 1 : 0
        conversion = Conversion(kana: kana, keys: piece.keys, candidates: candidates, selected: selected)
        fixing.picked = ""
        showConvertingFix(&fixing, client)
        self.fixing = fixing
        return true
    }

    /// ⌃K/F7 or ⌃J/F6 on a whole word fixed as Japanese: katakana (or hiragana) first, Space flips,
    /// Return confirms the fix.
    private func showKanaFormsInFix(_ katakanaFirst: Bool, kana: String? = nil, keys: String? = nil,
                                    _ fixing: inout Fixing, _ client: TextClient) -> Bool {
        guard let piece = fixing.pieces.first else { return false }
        let kana = kana ?? committedReading(piece.keys, as: .japanese)
        guard !kana.isEmpty else { return false }
        let forms = [ConversionCandidate(text: RomajiComposer.katakana(kana), kanaCount: kana.count),
                     ConversionCandidate(text: kana, kanaCount: kana.count)]
        conversion = Conversion(kana: kana, keys: keys ?? piece.keys,
                                candidates: katakanaFirst ? forms : forms.reversed(), selected: 0)
        if fixing.kanji == nil { fixing.picked = "" }
        showConvertingFix(&fixing, client)
        self.fixing = fixing
        return true
    }

    /// The fix's marked text with the conversion in the clause, its clause being converted thick.
    private func showConvertingFix(_ fixing: inout Fixing, _ client: TextClient) {
        guard let conversion else { return }
        fixing.kanji = fixing.picked + conversion.display
        let (text, clause) = fixingText(&fixing)
        fixing.shown = text
        client.setMarkedText(text, selectedClause: clause, replacing: nil)
        readings = nil // the candidate window is the list now
    }

    /// Keys while a fixed word is converted to kanji, as `handleConverting` takes them: Space and
    /// ↑/↓ go through the candidates, ←/→ resize the clause, Return or a digit picks one (the rest
    /// of the reading converted next, the fix confirmed after the last), Esc, Delete or the switch
    /// key go back to the kana, still fixing; anything else confirms the fix as shown and is
    /// handled again.
    private func handleConvertingFix(_ key: Key, _ fixing: inout Fixing, client: TextClient, cased: TextClient) -> Bool {
        guard var conversion else { return false }
        switch key {
        case .printable(" "), .down, .shiftSpace:
            conversion.selected = (conversion.selected + 1) % conversion.candidates.count
        case .up:
            conversion.selected = (conversion.selected + conversion.candidates.count - 1) % conversion.candidates.count
        case .left, .right, .shiftLeft, .shiftRight:
            let shorter = key == .left || key == .shiftLeft
            guard let resized = resizeFirstClause(conversion, by: shorter ? -1 : 1) else { return true }
            conversion = resized
        case .printable(let ch) where ch.isNumber:
            let start = conversion.selected / Conversion.pageSize * Conversion.pageSize
            guard let n = ch.wholeNumberValue, n >= 1, start + n - 1 < conversion.candidates.count else {
                confirmFixing(client: client)
                return handle(key, client: cased)
            }
            conversion.selected = start + n - 1
            return pickInFix(conversion, &fixing, client)
        case .enter:
            return pickInFix(conversion, &fixing, client)
        case .katakana, .hiragana:
            return showKanaFormsInFix(key == .katakana, kana: conversion.kana, keys: conversion.keys, &fixing, client)
        case .escape, .cycle, .delete:
            self.conversion = nil
            fixing.kanji = nil
            fixing.picked = ""
            showFixing(&fixing, client)
            self.fixing = fixing
            return true
        default:
            confirmFixing(client: client)
            return handle(key, client: cased)
        }
        self.conversion = conversion
        showConvertingFix(&fixing, client)
        self.fixing = fixing
        return true
    }

    /// The selected candidate picked: learned, and the rest of the reading converted next; after
    /// the last clause the fix is confirmed, as Return confirms it with nothing converted.
    func pickInFix(_ conversion: Conversion, _ fixing: inout Fixing, _ client: TextClient) -> Bool {
        let candidate = conversion.current
        learnConversion(candidate, for: conversion.kana)
        fixing.picked += candidate.text
        let rest = String(conversion.kana.dropFirst(candidate.kanaCount))
        let candidates = rest.isEmpty ? [] : conversionCandidates(for: rest)
        guard !candidates.isEmpty else {
            self.conversion = nil
            fixing.kanji = fixing.picked + rest
            self.fixing = fixing
            confirmFixing(client: client)
            return true
        }
        self.conversion = Conversion(kana: rest, keys: Self.keys(conversion.keys, after: candidate.kanaCount),
                                     candidates: candidates, selected: 0)
        showConvertingFix(&fixing, client)
        self.fixing = fixing
        return true
    }

    /// The readings the clause can take: its keys' own, or the ones every word in it has.
    private func clauseCycle(_ fixing: Fixing) -> [Language] {
        if fixing.count == 1 {
            let keys = clauseKeys(fixing)
            return fixing.language.cycle(for: keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: engineSplits(keys, digitBefore: clauseAfterDigit(fixing)))
        }
        let cycles = fixing.pieces.prefix(fixing.count).enumerated().map { i, word in
            word.language.cycle(for: i == 0 ? clauseKeys(fixing) : word.keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: false)
        }
        return [Language.english, .korean, .japanese].filter { language in cycles.allSatisfy { $0.contains(language) } }
    }

    /// The clause's keys in the first piece: between `lead` and `cut`.
    private func clauseKeys(_ fixing: Fixing) -> String {
        let keys = fixing.pieces[0].keys
        return String(keys.prefix(fixing.cut ?? keys.count).dropFirst(fixing.lead))
    }

    /// Whether a digit stands right before the clause.
    private func clauseAfterDigit(_ fixing: Fixing) -> Bool { afterDigit(fixing, at: fixing.lead) }

    /// Whether a digit stands right before the first piece's key `at`: the word's own, or one of its keys.
    private func afterDigit(_ fixing: Fixing, at: Int) -> Bool {
        guard let key = fixing.pieces[0].keys.prefix(at).last else { return fixing.pieces[0].digitBefore }
        return key.isASCII && key.isNumber
    }

    /// The reading a part of the first piece keeps outside the clause: as it went in, a mixed word's
    /// keys as typed (its split is no use on a part).
    private func asItWentIn(_ fixing: Fixing) -> Language {
        fixing.pieces[0].language == .mixed ? .english : fixing.pieces[0].language
    }

    /// The first piece's first `lead` keys, read as they went in.
    private func leadReading(_ fixing: Fixing, _ lead: Int) -> String {
        guard lead > 0 else { return "" }
        let reading = committedReading(String(fixing.pieces[0].keys.prefix(lead)), as: asItWentIn(fixing))
        let own = String(fixing.pieces[0].text.prefix(reading.count))
        return capitalizedByTheApp(reading, own) ? own : reading
    }

    /// Whether the clause can start `lead` keys in, the text before it being the word's own start. So it
    /// goes by whole syllables and kana (한|글, not 하|ㄴ글), and not into what the keys alone don't
    /// give: the Korean half of a mixed word, kanji, a guess.
    private func leadKeepsTheWord(_ fixing: Fixing, _ lead: Int) -> Bool {
        fixing.pieces[0].text.hasPrefix(leadReading(fixing, lead))
    }

    /// Whether the clause can end at key `cut`: anywhere when it starts at the word's start, the rest
    /// being read on its own, else where the rest as it went in is the word's own end, as for `lead`.
    private func cutKeepsTheWord(_ fixing: Fixing, _ cut: Int) -> Bool {
        guard fixing.lead > 0 else { return true }
        let rest = String(fixing.pieces[0].keys.dropFirst(cut))
        return fixing.pieces[0].text.hasSuffix(committedReading(rest, as: asItWentIn(fixing)))
    }

    /// The rest of a cut word: read on its own after the clause, or, when the clause starts inside the
    /// word too, as it went in, so that only the middle changes.
    private func restLanguage(_ fixing: Fixing, _ rest: String) -> Language {
        if fixing.lead > 0 { return asItWentIn(fixing) }
        return engine.decide(rest, context: DecisionContext(previousLanguage: fixing.language.sentenceLanguage, app: app,
                                                            japanese: japaneseEnabled, korean: koreanEnabled,
                                                            digitBefore: afterDigit(fixing, at: fixing.pieces[0].keys.count - rest.count))).language
    }

    /// The marked text as it reads now (the words it takes in, from the first), and where the clause
    /// is in it.
    private func fixingText(_ fixing: inout Fixing) -> (text: String, clause: NSRange) {
        var text = fixing.settled
        var clause = NSRange(location: utf16(text), length: 0)
        for (i, piece) in fixing.pieces.prefix(fixing.marked).enumerated() {
            let language: Language
            if i == 0, fixing.lead > 0 {
                text += leadReading(fixing, fixing.lead)
                clause.location = utf16(text)
            }
            if i == 0, let cut = fixing.cut {
                let rest = String(piece.keys.dropFirst(cut))
                let restReading = fixing.restLanguage ?? restLanguage(fixing, rest)
                fixing.restLanguage = restReading
                let headText = committedReading(clauseKeys(fixing), as: fixing.language, digitBefore: clauseAfterDigit(fixing))
                clause.length = utf16(headText)
                text += headText + committedReading(rest, as: restReading, digitBefore: afterDigit(fixing, at: cut))
                language = restReading
            } else if i == 0, fixing.lead > 0 {
                language = fixing.language
                text += committedReading(clauseKeys(fixing), as: language, digitBefore: clauseAfterDigit(fixing))
                clause.length = utf16(text) - clause.location
            } else if i < fixing.count {
                language = fixing.language
                text += (i == 0 ? fixing.kanji : nil) ?? piece.reading(as: language) { self.committedReading($0, as: $1, digitBefore: piece.digitBefore) }
                clause.length = utf16(text) - clause.location
                if i == 0, fixing.kanji != nil, let conversion {
                    // The clause being converted is drawn thick, as in kanji conversion.
                    clause = NSRange(location: clause.location + utf16(fixing.picked), length: utf16(conversion.current.text))
                }
            } else {
                language = piece.language
                text += piece.text
            }
            // The last word's space or symbol stays out of the marked text, as the field has it.
            if i < fixing.marked - 1 || boundaryMarked(fixing, i) { text += piece.boundary(in: language) }
        }
        return (text, clause)
    }

    /// The marked text ending with piece `i` takes in its space or symbol too where a switch changes
    /// it (3-set's symbol for a key, `typedBoundary`); not the line's last, which is `trailing`'s,
    /// unless it is the word just committed's (`lastBoundaryMarked`).
    private func boundaryMarked(_ fixing: Fixing, _ i: Int) -> Bool {
        i < fixing.pieces.count - 1 ? fixing.pieces[i].typedBoundary != nil : fixing.lastBoundaryMarked
    }

    /// The marked text takes in the next word, for → past the clause's end: taken away first (the
    /// caret at its start, where the text after it begins), then marked again with the word, over the
    /// word: marked text with a range goes at the caret, that much replaced from there, in macOS text
    /// views too (`marksFromCaret`). Only forward: the caret can't be put before text that stays
    /// after it, so a word ← gives back stays marked. Returns false if the added text no longer
    /// matches the field.
    private func growMark(_ fixing: inout Fixing, _ client: TextClient) -> Bool {
        let i = fixing.marked, previous = fixing.pieces[i - 1], next = fixing.pieces[i]
        var segment = boundaryMarked(fixing, i - 1) ? "" : previous.boundary(in: previous.language)
        segment += next.text + (boundaryMarked(fixing, i) ? next.boundary(in: next.language) : "")
        let markEnd = fixing.start + utf16(fixing.shown)
        guard client.text(in: NSRange(location: markEnd, length: utf16(segment))) == segment else { return false }
        fixing.marked += 1
        fixing.markOriginal += segment
        client.setMarkedText("")
        showFixing(&fixing, client, replacing: NSRange(location: fixing.start, length: utf16(segment)))
        return true
    }

    /// Tries to return the caret to the saved line end by inserting the remaining text over itself.
    /// `delta` is the marked text's change in UTF-16 length. Leaves the caret alone if it is unknown,
    /// a selection is active, it has reached that end, or the remaining text cannot be read.
    private func caretToLineEnd(_ fixing: Fixing, _ client: TextClient, delta: Int) {
        let caret = client.selectedRange()
        let end = fixing.end + delta
        guard caret.location != NSNotFound, caret.length == 0, caret.location < end,
              let rest = client.text(in: NSRange(location: caret.location, length: end - caret.location)) else { return }
        client.insertText(rest, replacing: NSRange(location: caret.location, length: end - caret.location))
    }

    /// Shows the fix's marked words (in place of `range` when supplied), with the active clause
    /// selected and its available readings numbered under it, including cut and multiword clauses.
    private func showFixing(_ fixing: inout Fixing, _ client: TextClient, replacing range: NSRange? = nil) {
        fixing.restLanguage = nil // the clause changed: a cut word's rest is read again after it
        let (text, clause) = fixingText(&fixing)
        fixing.shown = text
        client.setMarkedText(text, selectedClause: clause, replacing: range)
        readings = clauseReadings(fixing)
        readings?.numbered = true
    }

    /// The readings the switch key goes through for the clause, listed under it as for a word being
    /// typed: a whole word's own (with what the dictionary says of it), a cut's front part's, or the
    /// words of a longer clause read together.
    private func clauseReadings(_ fixing: Fixing) -> Readings? {
        guard let first = fixing.pieces.first else { return nil }
        let render: (String, Language) -> String = { keys, language in self.committedReading(keys, as: language) }
        if fixing.cut != nil || (fixing.lead > 0 && fixing.count == 1) {
            let head = clauseKeys(fixing)
            let own = engine.decide(head, context: DecisionContext(app: app, japanese: japaneseEnabled, korean: koreanEnabled, digitBefore: clauseAfterDigit(fixing))).language
            return readings(of: head, as: fixing.language, decided: own, digitBefore: clauseAfterDigit(fixing))
        }
        if fixing.count == 1 { return readings(of: first.keys, as: fixing.language, decided: first.decided, digitBefore: first.digitBefore) }
        let cycle = clauseCycle(fixing)
        guard cycle.count > 1, let selected = cycle.firstIndex(of: fixing.language) else { return nil }
        let words = fixing.pieces.prefix(fixing.count)
        let texts = cycle.map { language in
            words.enumerated().map { i, piece in
                render(i == 0 ? clauseKeys(fixing) : piece.keys, language) + (i < words.count - 1 ? piece.boundary(in: language) : "")
            }.joined()
        }
        return Readings(texts: texts, languages: cycle, selected: selected)
    }

    /// Commits the fix as shown and tries to return the caret to the saved line end. Whole-word
    /// corrections are learned when allowed; a cut or split word teaches nothing and is forgotten,
    /// the words after it kept. Clears the fix
    /// without committing or learning if the client is nil or the marked range is misplaced.
    func confirmFixing(client cased: TextClient?) {
        guard var fixing else { return }
        self.fixing = nil
        let (text, _) = fixingText(&fixing)
        // Kanji conversion goes in as shown, as on a focus change while converting.
        let converting = conversion
        conversion = nil
        guard let cased else { return }
        let client = Self.uncased(cased)
        guard markLanded(fixing, client) else { return dropMisplacedMark(fixing, client) }
        if let converting { learnConversion(converting.current, for: converting.kana) }
        client.insertText(text, replacing: nil)
        let delta = utf16(text) - utf16(fixing.markOriginal)
        caretToLineEnd(fixing, client, delta: delta)
        removePlaceholder(fixing, client)
        let later = Array(recent.dropFirst(fixing.firstEntry + fixing.pieces.count))
        var updated = Array(recent.prefix(fixing.firstEntry))
        var lastBoundary = ""
        // A word fixed in part stays out: its keys no longer give its text. The words after it stay,
        // and nothing is learned from a fix of part of a word.
        let partial = fixing.split || fixing.partOfWord
        var location = fixing.start - (fixing.placeholder ? 1 : 0)
        for (i, piece) in fixing.pieces.enumerated() {
            if i == 0, partial {
                var front = fixing
                front.marked = 1
                location += utf16(fixingText(&front).text)
                if !boundaryMarked(fixing, 0) { location += utf16(piece.boundary(in: piece.language)) }
                continue
            }
            let language = i < fixing.count ? fixing.language : piece.language
            if !partial, i < fixing.count, piece.learns {
                if piece.fixedTo != nil, piece.guessed != nil, language != piece.language {
                    // A word fixed at its end, switched away from here: as when its fix is undone (`learnLeft`).
                    record(piece.keys, as: language, engineChoice: language == .korean ? .english : .korean)
                } else if piece.typed {
                    // As `wordEnds` does for a word finished with Space: a chosen reading is a
                    // correction even when it is Araso's own (that forgets one made before).
                    if fixing.chosen { record(piece.keys, as: language, engineChoice: piece.decided) }
                    else { engine.used(piece.keys, as: language) }
                } else if language != piece.language {
                    record(piece.keys, as: language, engineChoice: piece.decided)
                }
            }
            let word = i < fixing.count ? (i == 0 ? fixing.kanji : nil) ?? piece.reading(as: language) { self.committedReading($0, as: $1, digitBefore: piece.digitBefore) }
                                        : piece.text
            // A boundary left out of the marked text stays as it was in the field (3-set's `?` of a
            // word fixed to English).
            let boundary = i < fixing.count && boundaryMarked(fixing, i) ? piece.boundary(in: language)
                                                                          : piece.boundary(in: piece.language)
            if i < fixing.count { lastBoundary = boundary }
            let entry = Committed(keys: piece.keys, decided: piece.decided, committedAs: language, language: language,
                                  text: word + boundary, boundary: piece.boundary,
                                  location: location, previous: nil, learns: piece.learns,
                                  typedBoundary: piece.typedBoundary,
                                  guessed: language == piece.language ? piece.guessed : nil, fixedTo: piece.fixedTo,
                                  picked: i < fixing.count && fixing.chosen, digitBefore: piece.digitBefore)
            updated.append(entry)
            location += utf16(entry.text)
        }
        recent = updated + later.map { $0.moved(by: delta) }
        if later.isEmpty, fixing.count == fixing.pieces.count, !partial,
           fixing.trailing.allSatisfy(\.isWhitespace) {
            let existing = fixing.typedKeys == nil ? fixing.pieces.count : 0
            replaceRecentSentenceLanguages(dropping: existing, with: fixing.language, count: fixing.pieces.count)
        }
        resetRun()
        // The line ends with the fixed words, the caret back after the last one's space: a switch key
        // now changes that word as it does the word just committed. Not a cut word, which `recent`
        // doesn't keep; `cycle` checks the caret and the field when the key comes.
        if later.isEmpty, fixing.count == fixing.pieces.count, !partial, let last = recent.last,
           fixing.lastBoundaryMarked || fixing.trailing == lastBoundary {
            lastCommit = last
        }
    }

    /// The text's length in the field's UTF-16 range units.
    func utf16(_ text: String) -> Int { (text as NSString).length }

    /// Whether nothing is selected and the caret is where `range` ends. False where either place isn't
    /// known (NSNotFound, Int.max: a field that doesn't say, `[-1, 0]` from Windows' text service),
    /// asked before anything is added to it: that overflows, and `NSMaxRange` traps on it off macOS.
    func isCaret(_ caret: NSRange, rightAfter range: NSRange) -> Bool {
        caret.location != NSNotFound && range.location != NSNotFound && caret.length == 0
            && caret.location == NSMaxRange(range)
    }

    /// The words of the line that reach `location` or past it changed place or went: forgotten.
    func forgetRecent(from location: Int) {
        recent.removeAll { $0.location + utf16($0.text) > location }
    }


    /// The field itself, not as a word typed with Caps Lock sees it: fixing puts back text it didn't
    /// type (the rest of the line), which must keep its case. A word that went in in capitals reads
    /// as changed through it, so it isn't fixed.
    static func uncased(_ client: TextClient) -> TextClient { (client as? CapsLockClient)?.base ?? client }

    /// Whether the fix's marked text is where the fix put it: the marked range the app reports, or
    /// the place it reported right after the fix marked it (`Fixing.reportedMark`) with the length
    /// shown now. Notes a mismatch for the log.
    func markLanded(_ fixing: Fixing, _ client: TextClient) -> Bool {
        let wanted = NSRange(location: fixing.start, length: utf16(fixing.shown))
        let marked = client.markedRange()
        if marked == wanted { return true }
        if let reported = fixing.reportedMark, marked.location == reported, marked.length == wanted.length { return true }
        noteFixing("dropped", fixing, client)
        return false
    }

    /// The place the app reports for the fix's marked text right after it went in at the caret, kept
    /// when it isn't the fix's start though its length is right. Chrome and Electron apps (the Claude
    /// app, real keys, 2026-11-09) report the place where the caret was before the word was taken away,
    /// and keep it while the marked text is up, only its length following the text; the marked text
    /// itself is where the fix put it, and the field's text under it can't be read back there.
    private func noteReportedMark(_ fixing: inout Fixing, _ client: TextClient) {
        let reported = client.markedRange()
        guard reported.location != NSNotFound, reported.location != fixing.start,
              reported.length == utf16(fixing.shown) else { return }
        fixing.reportedMark = reported.location
    }

    /// Where the fix is and what the field holds around it, for the log: positions, lengths, and
    /// which of the fix's texts is where, never the text itself.
    private func noteFixing(_ what: String, _ fixing: Fixing, _ client: TextClient) {
        let wanted = NSRange(location: fixing.start, length: utf16(fixing.shown))
        let marked = client.markedRange()
        let original = NSRange(location: fixing.start, length: utf16(fixing.markOriginal))
        func kind(_ range: NSRange) -> String {
            guard range.location != NSNotFound, let text = client.text(in: range) else { return "nil" }
            if text == fixing.shown { return "shown" }
            if text == fixing.markOriginal { return "original" }
            return "other\(utf16(text))"
        }
        func find(_ text: String, in line: String) -> String {
            guard !text.isEmpty else { return "-" }
            let found = (line as NSString).range(of: text)
            return found.location == NSNotFound ? "none" : "\(found.location)"
        }
        let line = client.text(in: NSRange(location: 0, length: fixing.end + 64)) ?? ""
        let note = "fix \(what): wanted \(NSStringFromRange(wanted)) marked \(NSStringFromRange(marked)) "
            + "selected \(NSStringFromRange(client.selectedRange())) atWanted=\(kind(wanted)) atMarked=\(kind(marked)) "
            + "atOriginal=\(kind(original)) line=\(utf16(line)) shownAt=\(find(fixing.shown, in: line)) "
            + "originalAt=\(find(fixing.markOriginal, in: line)) start=\(fixing.start) end=\(fixing.end)"
        fixingNote = fixingNote.map { "\($0) | \(note)" } ?? note
    }

    /// A fix's marked text the app put somewhere else (at the caret): taken away, so the app can't
    /// put it in there later. Only clear of the text the fix was for: marked text over any of it may
    /// be that text, which taking it away would delete.
    private func dropMisplacedMark(_ fixing: Fixing, _ client: TextClient) {
        let marked = client.markedRange()
        let original = NSRange(location: fixing.start, length: utf16(fixing.original))
        guard marked.location != NSNotFound, marked.length > 0,
              NSIntersectionRange(marked, original).length == 0 else { return }
        client.setMarkedText("")
        removePlaceholder(fixing, client)
    }
}

/// `field` is `text` with only its first letter capitalized, what an app's automatic capitalization does.
func capitalizedByTheApp(_ text: String, _ field: String) -> Bool {
    guard let first = text.first, first.isASCII, first.isLowercase else { return false }
    return first.uppercased() + text.dropFirst() == field
}
