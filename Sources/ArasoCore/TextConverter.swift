/// Converts a whole line of QWERTY text word by word, carrying language context
/// across words exactly as the input method does while typing.
public struct TextConverter: Sendable {
    public let engine: DecisionEngine

    public init(engine: DecisionEngine) {
        self.engine = engine
    }

    public struct Word: Sendable {
        public let keys: String
        public let decision: Decision
    }

    public func convert(_ text: String) -> (output: String, words: [Word]) {
        var output = ""
        var words: [Word] = []
        var token = ""
        var previous: Language?
        var recent: [Language] = []

        func flushToken() {
            guard !token.isEmpty else { return }
            let earlier = recent.count == 3 && recent[0] == recent[1] && recent[0] != recent[2] ? recent[0] : nil
            let decision = engine.decide(token, context: DecisionContext(previousLanguage: previous, earlierLanguage: earlier))
            output += decision.output
            words.append(Word(keys: token, decision: decision))
            let lang = decision.language.sentenceLanguage
            previous = lang
            recent.append(lang)
            if recent.count > 3 { recent.removeFirst(recent.count - 3) }
            token = ""
        }

        for ch in text {
            if ch.isASCII && ch.isLetter {
                token.append(ch)
            } else {
                flushToken()
                output.append(ch)
                if ch.isNewline {
                    previous = nil
                    recent.removeAll()
                }
            }
        }
        flushToken()
        return (output, words)
    }
}
