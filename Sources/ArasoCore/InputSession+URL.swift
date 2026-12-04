import Foundation

extension InputSession {
    // MARK: - URLs and paths

    /// Whether a run of text without spaces is a URL or path from here on: `://`, `www.`, `~/`,
    /// `./` or `../` at its start, a path that starts with `/` and has another, `@` after
    /// something (an email; `@홍길동` is a mention) or `localhost:`. A lone `.` or `/` isn't one:
    /// L.A.로, TV/라디오 and 남/여 are Korean.
    static func hasURLMarker(_ run: String) -> Bool {
        run.contains("://") || run.contains("localhost:")
            || ["www.", "~/", "./", "../"].contains(where: run.hasPrefix)
            || (run.hasPrefix("/") && run.dropFirst().contains("/"))
            || run.dropFirst().contains("@")
    }

    /// The run of text before the word being typed: what went in since the last space, with
    /// what the field had before the caret when that isn't known (a pasted URL, a click).
    func run(_ client: TextClient) -> String {
        guard !runKnown else { return runText }
        runKnown = true
        let marked = client.markedRange(), cursor = client.selectedRange()
        // Up to the word being typed, if there is one on screen.
        let end = marked.location != NSNotFound ? marked.location : cursor.length == 0 ? cursor.location : NSNotFound
        guard end != NSNotFound else { return runText }
        let start = max(0, end - Self.runLookBehind)
        guard let before = client.text(in: NSRange(location: start, length: end - start)) else { return runText }
        let field = String(before.reversed().prefix { !$0.isWhitespace }.reversed())
        if field.hasSuffix(runText) { runText = field }
        return runText
    }

    /// How far back the field is read for the run (UTF-16 units).
    private static let runLookBehind = 256

    /// Keeps the run up to date with text going in; Space, Tab and Return end it. A URL or path
    /// counts as English for the next word.
    func noteRun(_ text: String) {
        for ch in text {
            if ch.isWhitespace {
                if Self.hasURLMarker(runText) { previousLanguage = .english }
                runText = ""
                runKnown = true
            } else {
                runText.append(ch)
            }
        }
    }

    /// The app deleted the character before the caret, nothing being typed.
    func noteDeleted() {
        if runText.isEmpty { runKnown = false } else { runText.removeLast() }
    }

    /// The caret moved or the field changed: what is before the caret is read again when needed.
    func resetRun() {
        runText = ""
        runKnown = false
    }
}
