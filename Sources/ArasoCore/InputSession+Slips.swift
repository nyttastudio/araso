import Foundation

extension InputSession {
    // MARK: - Slips of the fingers

    /// The guess the word being typed goes in as at its end, without asking (`SlipGuesser.autoFix`):
    /// with `fixSlips` on, for a word the user didn't switch, outside URLs and Strict apps, in
    /// neither Japanese nor Caps Lock, that the dictionary doesn't know, and only where the engine
    /// reads the guess as Korean. A word with nothing before it is taken as after Korean (two
    /// syllables do). Asked before `finishWord`, which forgets what the word was.
    func slipFix(previous: Language?) -> SlipGuesser.Guess? {
        // Keys after text already in, with no boundary (the rest of a word split mid-word, 토마수 +
        // mgksxp), are a piece of a word: one slip from a word they aren't.
        guard fixSlips, koreanEnabled, forced == nil, pinned == nil, !inURLRun, !capsWord,
              !(runKnown && runText.last.map { $0.isLetter || $0.isNumber } == true),
              policy.conversionThreshold < AppPolicy.strictThreshold, currentLanguage() != .japanese,
              shortcutReading(partial: false) == nil,
              engine.rememberedLanguage(keys, app: app) == nil, engine.correctedOnce(keys, app: app) == nil,
              let guess = Self.slipGuesser.autoFix(keys, afterKorean: previous == .korean || previous == nil,
                                                   shownAsKoreanAfterKorean: previous == .korean && currentLanguage() == .korean),
              engine.decide(guess.keys, context: DecisionContext(previousLanguage: previous, app: app,
                                                                 japanese: japaneseEnabled, korean: koreanEnabled)).language == .korean
        else { return nil }
        return guess
    }

    /// The word just committed in place of the guess it went in as: what the engine had for the keys,
    /// its boundary kept. Nil where the caret isn't right after it or the field no longer has it.
    func undoFix(_ commit: Committed, client: TextClient) -> Committed? {
        let range = NSRange(location: commit.location, length: utf16(commit.text))
        let caret = client.selectedRange()
        guard isCaret(caret, rightAfter: range), client.text(in: range) == commit.text else { return nil }
        let language = commit.decided
        let text = committedReading(commit.keys, as: language) + commit.boundary(in: language)
        client.insertText(text, replacing: range)
        if runText.hasSuffix(commit.text) { runText = String(runText.dropLast(commit.text.count)) + text }
        if commit.inLine == nil { replaceLastSentenceLanguage(language) }
        var undone = Committed(keys: commit.keys, decided: commit.decided, committedAs: commit.committedAs,
                               language: language, text: text, boundary: commit.boundary, location: commit.location,
                               previous: commit.previous, learns: commit.learns, typedBoundary: commit.typedBoundary,
                               fixedTo: commit.fixedTo)
        undone.inLine = commit.inLine
        undone.digitBefore = commit.digitBefore
        undone.firstText = commit.firstText ?? commit.text
        return undone
    }

    /// Whether a long press of the switch key has a word to guess at, for the wave drawn while it
    /// is held.
    public var canGuess: Bool {
        koreanEnabled && KoreanLayout.current == .dubeolsik && fixing == nil && conversion == nil && !inVimNormalMode
            && (!keys.isEmpty || lastCommit != nil)
    }

    /// The word just committed, without its boundary, for measuring it on screen.
    public var committedWord: String? {
        lastCommit.map { String($0.text.dropLast($0.boundary.count)) }
    }

    /// The long press: the word being typed goes in as shown (as Return confirms it), then the word
    /// just committed shows its first guess in its place, the rest listed (`guesses`). With nothing to
    /// guess the list is empty, for the input method to say so, and the key goes nowhere.
    func openGuesses(_ client: TextClient) -> Bool {
        if conversion != nil { return true }
        // Where keys need marked text, the word being typed stays marked: it needn't go in only to be
        // taken away, and the caret wouldn't be after it yet.
        // So too where the field can't read back what is marked (Ghostty, real keys, 2026-11-05): it could
        // not be checked or replaced once in.
        let list = keys.isEmpty ? [] : Self.slipGuesser.guesses(for: keys)
        let shown = client.markedRange()
        let unreadable = !keys.isEmpty && shown.location != NSNotFound && client.text(in: shown) == nil
        let stayMarked = (client.keysOnlyWhileMarked || unreadable) && !list.isEmpty
        let hadWord = !keys.isEmpty
        if hadWord, heldBoundary != nil || !confirmTyped(client, insert: !stayMarked) { commit(client: client) }
        guard keys.isEmpty, let pending = lastCommit else {
            // A held word went in with its boundary, which leaves no word just committed to replace.
            if hadWord { guesses = Guesses(texts: [], selected: 0, changed: []) }
            return true
        }
        let guessed = stayMarked ? list : Self.slipGuesser.guesses(for: pending.keys)
        guard !guessed.isEmpty else {
            guesses = Guesses(texts: [], selected: 0, changed: [])
            return true
        }
        guessing = (guessed, 0, pending, client.keysOnlyWhileMarked || stayMarked)
        showGuess(0, client)
        // A word already in that the field can't give back (Ghostty, after Space) can't be replaced.
        if guessing == nil { guesses = Guesses(texts: [], selected: 0, changed: []) }
        return true
    }

    /// The keys while guesses are listed, as in the candidate window: the long press again or ↓ the
    /// next, ↑ the one before, a digit picks one, Return keeps the one shown, Esc and Delete put the
    /// word back as it was. The switch key and any other key keep the one shown and go on as after
    /// any word (nil: `handle` goes on with the key), a guess that was marked going in first.
    func handleGuessing(_ key: Key, client: TextClient) -> Bool? {
        guard let state = guessing, lastCommit != nil else { guessing = nil; return nil }
        let count = state.list.count
        switch key {
        case .guess, .down:
            showGuess((state.selected + 1) % count, client)
            return true
        case .up:
            showGuess((state.selected + count - 1) % count, client)
            return true
        case .printable(let ch) where ch.wholeNumberValue.map({ (1...count).contains($0) }) == true:
            showGuess(ch.wholeNumberValue! - 1, client)
            keepGuess(client)
            return true
        case .enter:
            keepGuess(client)
            return true
        case .escape, .delete:
            guessing = nil
            putBack(state.before, marked: state.marked, client)
            return true
        default:
            settleMarkedGuess(client)
            guessing = nil
            return nil
        }
    }

    /// A guess clicked in the list: picked as its digit would.
    public func pickGuess(_ index: Int, client: TextClient) {
        guard let state = guessing, state.list.indices.contains(index) else { return }
        guesses = nil
        showGuess(index, client)
        keepGuess(client)
    }

    /// Guess `index` in the word's place, listed as selected.
    private func showGuess(_ index: Int, _ client: TextClient) {
        guard var state = guessing, let current = lastCommit else { return }
        let range = NSRange(location: current.location, length: utf16(current.text))
        let marked = client.markedRange(), isMarked = state.marked && marked.location != NSNotFound && marked.length > 0
        let caret = client.selectedRange()
        guard isMarked || (isCaret(caret, rightAfter: range) && client.text(in: range) == current.text) else {
            guessing = nil
            return
        }
        let base = state.before, guess = state.list[index]
        let text = guess.text + base.boundary(in: .korean)
        if !state.marked {
            client.insertText(text, replacing: range)
        } else if isMarked {
            client.setMarkedText(text)
        } else {
            client.setMarkedText(text, replacing: range)
        }
        if runText.hasSuffix(current.text) { runText = String(runText.dropLast(current.text.count)) + text }
        if base.inLine == nil { replaceLastSentenceLanguage(.korean) }
        var shown = Committed(keys: base.keys, decided: base.decided, committedAs: base.committedAs, language: .korean,
                              text: text, boundary: base.boundary, location: base.location, previous: base.previous,
                              learns: base.learns, typedBoundary: base.typedBoundary, guessed: guess.keys, fixedTo: base.fixedTo)
        shown.inLine = base.inLine
        shown.digitBefore = base.digitBefore
        shown.firstText = base.firstText ?? base.text
        lastCommit = shown
        state.selected = index
        guessing = state
        let own = HangulComposer.compose(keys: base.keys)?.text ?? base.keys
        guesses = Guesses(texts: state.list.map(\.text), selected: index,
                          changed: state.list.map { SlipGuesser.changed(from: own, to: $0.text) })
    }

    /// The guess shown stays, and the list closes. Picked by hand, it teaches nothing, except that keys
    /// the dictionary remembers (a fix undone before, or a switch) are forgotten: the user meant a word.
    /// A fix picked again after Delete undid it (a Delete meant for the text) is no fix any more: the
    /// next Delete is the app's.
    private func keepGuess(_ client: TextClient) {
        guard let state = guessing, let shown = lastCommit else { return }
        settleMarkedGuess(client)
        guessing = nil
        guesses = nil
        lastCommit?.fixedTo = nil
        if engine.rememberedLanguage(state.before.keys, app: app) != nil || engine.correctedOnce(state.before.keys, app: app) != nil {
            engine.forget(state.before.keys)
            learned = Learned(text: String(shown.text.dropLast(shown.boundary.count)), language: .korean, learning: .forgot)
        }
    }

    /// A guess shown as marked text goes in as it is.
    func settleMarkedGuess(_ client: TextClient) {
        guard guessing?.marked == true, let shown = lastCommit, client.markedRange().location != NSNotFound else { return }
        client.insertText(shown.text, replacing: nil)
    }

    /// The word just committed back as `before`, where a guess was shown.
    private func putBack(_ before: Committed, marked: Bool, _ client: TextClient) {
        guard let current = lastCommit else { return }
        if marked, client.markedRange().location != NSNotFound {
            client.insertText(before.text, replacing: nil)
            if runText.hasSuffix(current.text) { runText = String(runText.dropLast(current.text.count)) + before.text }
            if before.inLine == nil { replaceLastSentenceLanguage(before.language) }
            lastCommit = before
            return
        }
        let range = NSRange(location: current.location, length: utf16(current.text))
        guard client.text(in: range) == current.text else { lastCommit = before; return }
        client.insertText(before.text, replacing: range)
        if runText.hasSuffix(current.text) { runText = String(runText.dropLast(current.text.count)) + before.text }
        if before.inLine == nil { replaceLastSentenceLanguage(before.language) }
        lastCommit = before
    }
}
