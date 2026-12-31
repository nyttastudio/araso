import Foundation

extension InputSession {
    // MARK: - The line's first word

    /// With `fixPreviousWord` on: the first word of a line, in as English with nothing before it to go
    /// by, becomes Korean when the word after it is Korean and the same keys are a Korean word after
    /// Korean (so rkqtdmfh → 내 값으로). Asked with the key after that word's Space: Chromium puts an
    /// insert without a range in only once the key is done, one with a range at once, so on the
    /// Space's own key the word just put in went in twice (#49).
    ///
    /// Both words are replaced as one range up to the caret, the only kind macOS text views put where
    /// it says (`TextClient.marksFromCaret`). Not a word the user switched, taught or typed in a URL.
    func fixFirstWord(_ cased: TextClient) {
        guard fixPreviousWord, koreanEnabled, keys.isEmpty, !capsWord,
              policy.conversionThreshold < AppPolicy.strictThreshold,
              let second = lastCommit, second.inLine == nil, second.language == .korean, second.boundary == " ",
              let first = recent.last,
              first.language == .english, first.decided == .english, first.committedAs == .english,
              first.firstText == nil, !first.picked, first.learns, first.guessed == nil, first.boundary == " ",
              first.location + utf16(first.text) == second.location,
              second.text.dropLast().allSatisfy({ ("가"..."힣").contains($0) }),
              engine.rememberedLanguage(first.keys, app: app) == nil, engine.correctedOnce(first.keys, app: app) == nil
        else { return }
        let decision = engine.decide(first.keys, context: DecisionContext(previousLanguage: .korean, app: app,
                                                                          japanese: japaneseEnabled, korean: koreanEnabled))
        guard decision.language == .korean, decision.confidence >= policy.conversionThreshold,
              !decision.output.isEmpty, decision.output.allSatisfy({ ("가"..."힣").contains($0) }) else { return }

        let client = Self.uncased(cased)
        let range = NSRange(location: first.location, length: utf16(first.text) + utf16(second.text))
        guard isCaret(client.selectedRange(), rightAfter: range), startsLine(first.location, client),
              let now = client.text(in: range), now.hasSuffix(second.text) else { return }
        // The app may have put a capital on the line's first letter (So).
        let front = String(now.dropLast(second.text.count))
        guard front == first.text || capitalizedByTheApp(first.text, front) else { return }

        let text = decision.output + first.boundary
        client.insertText(text + second.text, replacing: range)
        // Korean is what was shown: switched back to English later, that is a correction to learn.
        recent[recent.count - 1] = Committed(keys: first.keys, decided: .korean, committedAs: .korean, language: .korean,
                              text: text, boundary: first.boundary, location: first.location,
                              previous: first.previous, learns: first.learns)
        lastCommit = second.moved(by: utf16(text) - utf16(first.text))
        if recentLanguages.count >= 2 { recentLanguages[recentLanguages.count - 2] = .korean }
    }

    /// Whether `location` is the field's start or right after a line break, as far as the field says.
    private func startsLine(_ location: Int, _ client: TextClient) -> Bool {
        if location == 0 { return true }
        return client.text(in: NSRange(location: location - 1, length: 1))?.last?.isNewline == true
    }
}
