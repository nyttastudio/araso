import Foundation

/// The text field the input method is typing into. Ranges are UTF-16, like NSString.
public protocol TextClient: AnyObject {
    func setMarkedText(_ text: String)
    /// Marked text in place of `range`, text the app already has (the marked text, if any, goes too).
    func setMarkedText(_ text: String, replacing range: NSRange)
    /// `range == nil` replaces the marked text (or the selection if nothing is marked).
    func insertText(_ text: String, replacing range: NSRange?)
    func selectedRange() -> NSRange
    func markedRange() -> NSRange
    func text(in range: NSRange) -> String?
    /// Marked text being converted to kanji: `selectedClause` (UTF-16, within `text`) is the clause
    /// the candidates are for, drawn thick as Japanese IMEs do; the rest of the reading is thin.
    /// `range` as in `setMarkedText(_:replacing:)`.
    func setMarkedText(_ text: String, selectedClause: NSRange, replacing range: NSRange?)
    /// Marked text can be anywhere in the field, not only at the caret: what fixing a word earlier
    /// in the line needs (fcitx5's preedit, and a word Windows keeps out of a classic app's field,
    /// are always at the caret).
    var marksAnywhere: Bool { get }
    /// Marked text with a range to replace goes where the caret is, whatever range is named (macOS's
    /// text views, the settings window's at least): marking a word away from the caret has to move
    /// the caret to it first.
    var marksFromCaret: Bool { get }
    /// An insert with a range, sent with the key right after the key whose insert changed the text,
    /// goes where it says. Not in macOS text views (Notes, 2026-10-30): marking the word a switch key
    /// just changed has to wait for the app to move the caret (`fixAfterArrow`).
    var insertsRightAfterAnInsert: Bool { get }
    /// An empty insert, to delete a range, never reaches the field (macOS: `startSymbol`, Notes): a fix
    /// at the field's start has the caret put there with a zero-width space (`Fixing.placeholder`).
    /// Elsewhere (fcitx5) an empty insert takes the word away and leaves the caret there.
    var dropsEmptyInserts: Bool { get }
    /// With nothing marked, the app takes Esc, Delete, Return and the arrows without showing them to the
    /// input method, and the caret it reports catches up with an insert only after this key (Terminal,
    /// real keys, 2026-11-05): a guess stays marked while its list is open, so those keys still work.
    var keysOnlyWhileMarked: Bool { get }
}

public extension TextClient {
    var marksAnywhere: Bool { true }
    var marksFromCaret: Bool { false }
    var insertsRightAfterAnInsert: Bool { true }
    var dropsEmptyInserts: Bool { false }
    var keysOnlyWhileMarked: Bool { false }

    /// A client that draws no clauses shows the plain marked text.
    func setMarkedText(_ text: String, selectedClause: NSRange, replacing range: NSRange?) {
        if let range { setMarkedText(text, replacing: range) } else { setMarkedText(text) }
    }
}

/// Per-client typing state: the word being composed, the language of the previous
/// word, the last committed word (so Esc right after a commit can change it), and
/// an in-progress kana→kanji conversion.
///
/// While a word is being composed:
///   letters        extend it; the underlined preview shows the likely language
///   switch key     cycle it: english → english+particle (github에) → korean → japanese
///                  (the app's `switchKeys`: Esc, or `.cycle` for ⇧Esc and the others). Where
///                  Esc isn't one, or inside a vim that reports its modes, Esc commits and goes
///                  to the app
///   Delete         remove the last kana of a Japanese phrase; in Korean the last jamo of the
///                  syllable being typed, then whole syllables (as the system's 2-set does);
///                  else the last keystroke. The word keeps its language until the next letter.
///                  With live conversion the last clause goes back to kana (今日はいい天気 →
///                  今日はいいてん) until a letter completes a kana, as in macOS's.
///   Space          English/Korean: commit, then a space. Japanese: convert to kanji
///                  (`AppPolicy.holdSpace`: the space goes inside the underline instead, and the
///                  word stays the word being typed until the next one starts; a symbol is held
///                  the same way, and Space on a word held with a symbol commits it)
///                  (with `fullWidthSpace`, a space after Japanese text is full-width; ⇧Space
///                  types the other width)
///   0–9            with `fullWidthDigits`, after Japanese text or inside a phrase they are part
///                  of it, full-width (１２３, ０３－１２３４); Space offers the half-width form
///                  Otherwise the app types them; a switch key right after digits or symbols it
///                  typed makes them Japanese (123 → １２３, [ → 「), and in Japanese text a romaji
///                  word straight after a number is a counter, converted with it (3ji → 3時)
///   symbols        , . ? ! - ' inside a Japanese phrase are part of it (、。？！ー); otherwise
///                  a symbol commits the word, then types the key (`holdSpace`: held like Space)
///   Return         commit the word as shown, and nothing else (the next Return is the app's);
///                  with `returnConfirmsOnly` off the app gets it too, except after Japanese
///   anything else  commit and let the app handle the key
///   ⌘ going down   the word goes in (a held one with its boundary) before the shortcut
///                  (`commandPressed`; Ctrl on Windows and Linux only a held one, `heldWordOnly`)
/// While converting to kanji (candidate window open):
///   Space / ↓      next candidate          ↑      previous candidate
///   1–9            commit that candidate   Return commit the selected candidate
///   Esc            back to kana            letters/punctuation  commit, then keep typing
///   Delete         as macOS's Japanese input: without live conversion, commit what is shown less
///                  its last character (変換 → 変); with it, back to typing the phrase, its last
///                  clause as kana less one (今日はいい天気 → 今日はいいてん)
///   A candidate that covers only the start of the reading commits that part and
///   continues converting the rest.
/// Right after a word was committed with space/punctuation:
///   switch keys    cycle that committed word the same way (`AppPolicy.switchKeys`: Esc, or
///                  `.cycle` for the others).
///   Delete         the app deletes the space or punctuation; the word can still be changed.
/// A word earlier in the line, the caret on it (`Fixing`):
///   `.cycle`       mark it again where it is, read the next way; again: the next reading
///   ←/→            the part being fixed a key shorter or longer at its end (the next word past a
///                  word's end)
///   ⇧←/⇧→          its start left or right, inside its first word, where what is left before it is
///                  the word's own start; then ←/→ too keep what is after it the word's own end.
///                  ⇧← on the word being typed starts a fix, cut by a key as ← cuts it
///   Return         settle a cut front part, else put the fix in; Esc (where it isn't a switch key)
///                  and Delete put it all back; anything
///                  else puts it in and goes on. The caret goes back to the end of the line.
/// A `.cycle` with nothing to change is dropped, never passed to the app.
///                  The same correction made twice is learned for good.
@MainActor
public final class InputSession {
    public enum Key: Equatable {
        case letter(Character)
        case delete
        case escape
        /// A switch key other than Esc (⇧Esc, a right ⌥ tap…), sent only where it is chosen.
        case cycle
        /// A switch key held (a right ⌥ pressed half a second or more): what the word could have been
        /// meant as, one slip of the fingers undone (`SlipGuesser`), listed to pick from (`guesses`).
        case guess
        /// Space, digit or punctuation typed by the input method.
        case printable(Character)
        /// ⇧Space: a space of the other width (full-width where Space types a half-width one).
        case shiftSpace
        case enter
        case up
        case down
        /// ←/→: while converting, shorten or lengthen the first clause; otherwise like `other`.
        case left
        case right
        /// ⇧←/⇧→: while fixing, move the start of the part being fixed; ⇧← on the word being typed
        /// starts a fix, cut by a key. While converting, as ←/→.
        case shiftLeft
        case shiftRight
        /// ⌃K / F7 and ⌃J / F6: the Japanese reading as katakana / hiragana.
        case katakana
        case hiragana
        /// Tab, shortcuts…: commit and let the app handle the key.
        case other

        /// The character a letter or printable key types.
        var character: Character? {
            switch self {
            case .letter(let ch), .printable(let ch): return ch
            default: return nil
            }
        }
    }

    /// A kana→kanji conversion in progress, or the phrases of a Korean or English text
    /// replacement shortcut offered the same way (`language`).
    public struct Conversion: Equatable {
        /// The reading still being converted (the shortcut, for phrases).
        public let kana: String
        /// The romaji that produced `kana`, so Esc can go back to editing it.
        public let keys: String
        public let candidates: [ConversionCandidate]
        public var selected: Int
        /// The user chose Japanese for these keys with Esc (going back to kana keeps that).
        var userForced = false
        /// Digits the app had already typed just before the phrase, taken into the reading
        /// (3ji → 3じ → 3時); not part of `keys`.
        var numberPrefix = ""
        /// Japanese for kana→kanji; Korean or English for a shortcut's phrases (ㅈㅅ entered more
        /// than once), which go in with the space that offered them and teach the converter nothing.
        var language = Language.japanese
        /// An earlier clause of this phrase was already inserted (`commitCandidate` with `rest` left).
        var committedClause = false

        public var current: ConversionCandidate { candidates[selected] }
        /// How many candidates the window shows at a time, numbered 1 to 9 for the digit keys.
        public static let pageSize = 9
        /// What the user sees: the selected candidate, then any reading it doesn't cover.
        public var display: String { current.text + String(kana.dropFirst(current.kanaCount)) }
        /// The selected candidate's place in `display`: the clause being converted (今日は in
        /// 今日は|いいてんき).
        public var selectedClause: NSRange { NSRange(location: 0, length: (current.text as NSString).length) }
    }

    /// The readings a switch key goes through for the word it just changed, in order, and the
    /// one now shown: what the input method lists under the caret.
    public struct Readings: Equatable {
        public let texts: [String]
        /// Each reading's language, for its tag in the list.
        public let languages: [Language]
        public let selected: Int
        /// Araso's own reading, as if the keys had never been corrected, whatever the dictionary
        /// says: the one switching back to forgets a remembered word.
        public var own: Int? = nil
        /// The reading the dictionary remembers, learned for good or added by hand: the keys go in
        /// as it when left alone, over Araso's own.
        public var remembered: Int? = nil
        /// The reading the keys were corrected to once: the engine leans to it, and choosing it
        /// again learns it for good.
        public var once: Int? = nil
        /// The digits pick a reading (1 for the first), as in the candidate window: while fixing.
        public var numbered = false
    }

    /// The long press's guesses for the word just committed (`Key.guess`): each as it goes in, the
    /// one in the word's place selected, and which characters of each differ from the keys' own
    /// reading (`SlipGuesser.changed`). No texts: there was nothing to guess.
    public struct Guesses: Equatable {
        public let texts: [String]
        public let selected: Int
        public let changed: [Range<Int>]
    }

    /// A correction the dictionary just took: the first one (the engine leans that way from now
    /// on), the second, the word learned for good, or a switch back to Araso's own reading that
    /// forgot it. The input method shows it by the word.
    public struct Learned: Equatable {
        public let text: String
        public let language: Language
        public var learning: DictionaryEngine.Learning = .forGood
    }

    struct Committed {
        let keys: String
        /// What Araso chose before any Esc.
        let decided: Language
        /// What it went in as (Esc after the commit changes `language`).
        let committedAs: Language
        let language: Language
        /// Exactly what was inserted: the word plus its boundary character. The app's capital on its
        /// first letter is taken in when a switch key comes (`adoptAppCapitals`); `keys` stay as typed.
        var text: String
        let boundary: String
        let location: Int
        let previous: Language?
        /// A segment of a URL or path: a switch there isn't a correction to learn.
        var learns = true
        /// The key as typed when `boundary` is 3-set's symbol for it (B for ?): what the boundary
        /// goes back to when the word is switched out of Korean (지냈어? → ldhr2jtB).
        var typedBoundary: String?
        /// A word earlier in the line switched where it is (`switchInPlace`): its place in `recent`
        /// and its length before, so the window closing updates it there instead of adding it.
        var inLine: (index: Int, length: Int)?
        /// What went in before a switch key changed it (nil: as it is): what Esc on its fix puts back.
        var firstText: String?
        /// The keys of the guess in the word's place (`SlipGuesser`), picked from the long press's list
        /// or put in at the word's end (`fixedTo`); nil: the keys' own reading. `keys` stay as typed.
        var guessed: String?
        /// The guess the word went in as without asking (`slipFix`). Left for another reading, the keys
        /// are learned as that one when the window closes, so they aren't fixed again.
        var fixedTo: String?
        /// Live conversion's kanji put in by a ⌘ that may be a switch key's (`commandPressed`): the
        /// switch key shows its kana first, as it does while the phrase is typed.
        var kanaFirst = false
        /// Its reading was picked with a switch key while it was typed or in a fix, also the one Araso
        /// had chosen: `fixFirstWord` leaves it. (Switched after it went in: `firstText`.)
        var picked = false
        /// It was typed straight after a digit (`DecisionContext.digitBefore`), which its mixed reading
        /// goes by: 1개-2cm is that again when the switch key comes back to it.
        var digitBefore = false

        /// The word as it went in, before any switch key: the fix's Esc puts it back (`Fixing.revert`).
        var beforeSwitching: Committed {
            Committed(keys: keys, decided: decided, committedAs: committedAs, language: committedAs,
                      text: firstText ?? text, boundary: boundary, location: location, previous: previous,
                      learns: learns, typedBoundary: typedBoundary, guessed: fixedTo, fixedTo: fixedTo, picked: picked, digitBefore: digitBefore)
        }

        /// The same word after Delete took back its boundary's last character (all of it but a
        /// symbol and what followed, `followed(by:)`).
        var withoutBoundary: Committed {
            var word = Committed(keys: keys, decided: decided, committedAs: committedAs, language: language,
                                 text: String(text.dropLast()), boundary: String(boundary.dropLast()), location: location,
                                 previous: previous, learns: learns,
                                 typedBoundary: boundary.count > 1 ? typedBoundary.map { String($0.dropLast()) } : nil,
                                 guessed: guessed, fixedTo: fixedTo, picked: picked, digitBefore: digitBefore)
            word.firstText = firstText.map { String($0.dropLast()) }
            return word
        }

        /// The same word with another symbol or a space typed after its boundary.
        func followed(by ch: Character) -> Committed {
            var word = Committed(keys: keys, decided: decided, committedAs: committedAs, language: language,
                                 text: text + String(ch), boundary: boundary + String(ch), location: location,
                                 previous: previous, learns: learns, typedBoundary: typedBoundary.map { $0 + String(ch) },
                                 guessed: guessed, fixedTo: fixedTo, picked: picked, digitBefore: digitBefore)
            word.firstText = firstText.map { $0 + String(ch) }
            return word
        }

        /// The boundary as it goes in after the word in `language`.
        func boundary(in language: Language) -> String {
            language == .korean ? boundary : typedBoundary ?? boundary
        }

        /// The same word where text before it grew or shrank by `delta` UTF-16 units.
        func moved(by delta: Int) -> Committed {
            Committed(keys: keys, decided: decided, committedAs: committedAs, language: language, text: text,
                      boundary: boundary, location: location + delta, previous: previous, learns: learns,
                      typedBoundary: typedBoundary, guessed: guessed, fixedTo: fixedTo, picked: picked, digitBefore: digitBefore)
        }
    }

    public let engine: DictionaryEngine
    private let japaneseConverter: JapaneseConverter?
    /// Saves the converter this session was made with, unless it is `current` (the one the runtime
    /// keeps, which saves itself) or one a kanji reset threw away (saving it would bring back what
    /// the reset deleted): a session replaced or detached after a settings change dropped its
    /// converter commits what it was converting first, and the kanji picked there would be lost.
    public func saveConverter(unless current: JapaneseConverter?, discarded: DiscardedConverters? = nil) {
        guard let japaneseConverter, japaneseConverter !== current,
              discarded?.contains(japaneseConverter) != true else { return }
        japaneseConverter.save()
    }

    /// The kana→kanji converter, only where Japanese is on: an app that turns it off gets no
    /// conversion and no live conversion, as with Japanese off everywhere.
    public var converter: JapaneseConverter? { japaneseEnabled ? japaneseConverter : nil }
    /// Japanese as the Languages tab sets it: what an app without its own `japanese` gets.
    public let japaneseDefault: Bool
    /// Japanese in the app typed into (`AppPolicy.japanese`, else the Languages tab), picked again
    /// on `activate`. Off, the engine is asked without Japanese, as with it off everywhere.
    public var japaneseEnabled: Bool { policy.japanese(default: japaneseDefault) }
    /// Korean as the Languages tab sets it, and in the app typed into (`AppPolicy.korean`), as for
    /// Japanese. Off, nothing reads as Korean: the engine, the switch key's readings, the typo
    /// guesses, 3-set's digit and symbol keys.
    public let koreanDefault: Bool
    public var koreanEnabled: Bool { policy.korean(default: koreanDefault) }
    /// 3-set is the layout Korean is typed on, and Korean is on.
    var typesSebeolsik: Bool { koreanEnabled && KoreanLayout.current.isSebeolsik }
    public internal(set) var keys = ""
    public internal(set) var app: String?
    public internal(set) var policy = AppPolicy.standard
    public internal(set) var conversion: Conversion?
    /// Set by a switch key that changed a word (being typed or just committed), cleared by the
    /// next key: the readings to list while the user picks one.
    public internal(set) var readings: Readings?
    /// Set by the key that made a correction stick (`Learned`), cleared by the next one.
    public internal(set) var learned: Learned?
    /// Set by a long press of the switch key (`Key.guess`) while its guesses are listed, cleared by the
    /// key that picks one or goes on.
    public internal(set) var guesses: Guesses?
    /// The guesses listed, the one in the word's place, and the word as it was before the list: what
    /// Esc puts back. `marked`: the one shown is marked text, not in the field yet (`keysOnlyWhileMarked`).
    var guessing: (list: [SlipGuesser.Guess], selected: Int, before: Committed, marked: Bool)?
    /// Set by the word end that put a guess in without asking (`slipFix`): the word, for the input
    /// method to show by it; cleared by the next key.
    public internal(set) var fixedSlip: String?
    /// A word that can't be Korean as typed, one slip from a word (`SlipGuesser.autoFix`), goes in as
    /// that word at its end (`Settings.fixSlips`).
    public let fixSlips: Bool
    /// The line's first word, in as English, becomes Korean once a Korean word follows it
    /// (`Settings.fixPreviousWord`).
    public let fixPreviousWord: Bool
    static let slipGuesser = SlipGuesser(korean: .shared)
    private let policies: AppPolicies
    var forced: Language?
    /// Whether `forced` is the user's choice (Esc) rather than "back to kana" after converting
    /// a phrase the engine read as Japanese anyway: only the user's choices are corrections.
    var forcedByUser = false
    /// The keys when a switch key last changed the word being typed. More keys after it learn that
    /// reading for these keys at once (`learnSwitchBeforeMore`), not for the word they make.
    var switchedKeys: String?
    /// The switch was learned as more keys came: the word, ending so, isn't learned again.
    var switchLearned = false
    /// The language the engine itself showed last, before any Esc: what a commit compares
    /// against, so a forced reading is never mistaken for the engine's own choice.
    var enginePreview: Language?
    /// The last `decide` kept a short token (3 keys or fewer, like a command) English only
    /// because the app is set to Strict. Longer words keep the hysteresis: applied to them it
    /// left 8% of Korean words English, against 5% this way, for the same English kept.
    var keptEnglishByStrict = false
    /// "henkan" came back from conversion as "henkan'" (the final n stays ん); dropped again
    /// if the word leaves Japanese, so English doesn't get an apostrophe nobody typed.
    var addedNMarker = false
    var previousLanguage: Language? {
        didSet {
            if previousLanguage == nil {
                openBrackets.removeAll()
                recentLanguages.removeAll()
            }
        } // a new context
    }
    /// Last up to three committed sentence languages since the last context reset, oldest first.
    var recentLanguages: [Language] = []

    /// Records a newly committed word's sentence language in the multi-word context window.
    func pushSentenceLanguage(_ language: Language) {
        let lang = language.sentenceLanguage
        previousLanguage = lang
        recentLanguages.append(lang)
        if recentLanguages.count > 3 { recentLanguages.removeFirst(recentLanguages.count - 3) }
    }

    /// Updates the most recently committed word's sentence language in place (switch, guess, undo).
    func replaceLastSentenceLanguage(_ language: Language) {
        replaceRecentSentenceLanguages(dropping: 1, with: language, count: 1)
    }

    /// Replaces `dropping` already-recorded tail entries with `count` entries of `language`
    /// (fixing several committed words replaces all of them; fixing a newly typed word drops 0 and
    /// appends 1).
    func replaceRecentSentenceLanguages(dropping: Int, with language: Language, count: Int) {
        let lang = language.sentenceLanguage
        previousLanguage = lang
        let drop = min(dropping, recentLanguages.count)
        if drop > 0 { recentLanguages.removeLast(drop) }
        recentLanguages.append(contentsOf: repeatElement(lang, count: count))
        if recentLanguages.count > 3 { recentLanguages.removeFirst(recentLanguages.count - 3) }
    }

    /// The surrounding sentence's language when the last word is a single foreign word embedded in
    /// it (`[A, A, B]` with `A != B`, e.g. `머지하지 말고 rebase 해`).
    var earlierLanguage: Language? {
        guard recentLanguages.count == 3,
              recentLanguages[0] == recentLanguages[1],
              recentLanguages[0] != recentLanguages[2] else { return nil }
        return recentLanguages[0]
    }
    var lastCommit: Committed?
    /// The word just committed, switched, then ← or → where the mark waits for the app's caret move
    /// (`deferFixing`): `caretMoved` makes it the fix. `right`: the arrow was →.
    var fixAfterArrow: (commit: Committed, right: Bool)?
    /// The words gone in with a space or symbol since the last Return, oldest first, once their
    /// flip window closed: a switch key with the caret on one fixes it (`startFixing`). Kept across
    /// clicks and arrow keys; each is checked against the field before it is used.
    var recent: [Committed] = []
    static let recentLimit = 20
    /// Past words being fixed (`Fixing`), shown as marked text where they are.
    public internal(set) var fixing: Fixing?
    /// Something is being typed, converted, fixed or guessed at, so it is still to go in.
    public var isComposing: Bool { !keys.isEmpty || conversion != nil || fixing != nil || guessing?.marked == true }
    /// The boundary (Space or a symbol) the word was ended with in an app set to hold it
    /// (`AppPolicy.holdSpace`): the word stays composed, shown with that character, until the next
    /// word starts or another key finishes it. A switch key still cycles it and Delete takes back
    /// only the boundary. Terminals can't give a finished word back (Ghostty reports its mouse
    /// selection as the caret), so this keeps the word on hand.
    var heldBoundary: Character? {
        didSet { if heldBoundary == nil { heldTyped = nil } }
    }
    /// The key as typed when `heldBoundary` is 3-set's symbol for it (B for ?): the boundary once
    /// the word is switched out of Korean, as `Committed.typedBoundary` is.
    var heldTyped: Character?
    /// The held boundary as it goes in after the word in `language`.
    func heldBoundary(in language: Language?) -> Character? {
        language == .korean ? heldBoundary : heldTyped ?? heldBoundary
    }
    /// The mode vim last reported (`vimChanged`), nil when no vim is reporting. In normal mode
    /// every key goes straight through; while vim reports at all, Esc is vim's.
    var vimMode: VimSignal?
    /// The user paused Araso in this text field (the pause key): keys go through as typed
    /// until the next tap or another text field.
    public internal(set) var paused = false
    /// Caps Lock was on when the word being typed (or the one just committed) started: the field
    /// is seen through `CapsLockClient` (`cased`), English going in in capitals.
    public internal(set) var capsWord = false
    /// Language of the current preview, so in-phrase symbols know where they belong.
    var previewLanguage: Language?
    /// The word being typed as last marked (`show`): what a fix of it starts from where the app
    /// doesn't give its marked text back (Chrome and Electron apps: `attributedSubstring` is nil).
    var shownWord = ""
    /// The last key passed to the app was a digit (so "." there is a decimal point).
    private var afterDigit = false
    /// On 3-set, the keys since the last Korean word are symbols typed straight after it (지냈어?,
    /// 그래...): 3-set's symbols go on there (⇧/ is !), as they do right after the word itself.
    private var afterKoreanSymbol = false
    /// The word being typed starts after a space or straight after Hangul: on 3-set its 0s may
    /// be ㅋㅋ there, not in 1,000 or 10:00.
    var startsAfterHangul = true
    /// The syllables the word being typed starts straight after (`DecisionContext.hangulBefore`).
    var hangulBefore = ""
    /// The word being typed starts straight after a digit (`DecisionContext.digitBefore`).
    var digitBefore = false
    /// Digits and symbols the app just typed for us, one after another, and where they start:
    /// a switch key right after them makes them Japanese (123 → １２３, [ → 「), and a Japanese
    /// phrase typed right after digits converts with them (3ji → 3時).
    var passedRun: (text: String, location: Int)?
    /// The word being typed started right after a number, in Japanese text: a counter (3ji → 3時).
    var afterNumberInJapanese = false
    /// The text gone in since the last Space, Tab or Return (`runKnown`), or since the caret moved
    /// or the field changed, when the text before the caret is read the first time it matters.
    var runText = ""
    var runKnown = false
    /// The word being typed is a segment of a URL or path (`hasURLMarker`): it goes in as typed.
    var inURLRun = false
    /// Live conversion: a Japanese phrase is shown as its top kanji candidate while it is typed,
    /// and committed that way.
    public let liveConversion: Bool
    /// Return on an underlined word only confirms it (`Settings.returnConfirmsOnly`).
    public let returnConfirmsOnly: Bool
    /// The language shown when Delete was pressed, held until the next letter: a shorter word
    /// may read differently (한국 → 한구, not 한rn), but it shouldn't change under the user.
    var pinned: Language?
    /// Where the Korean syllable being typed starts once Delete was used in the word: the system's
    /// 2-set input has committed everything before it, so those syllables delete whole and new
    /// jamo don't join them (세요 → 세ㅇ, not 셍). Nil until then: the word composes as one.
    var syllableStart: Int?
    /// Digits after Japanese text, and inside a Japanese phrase, are part of it and full-width
    /// (`Settings.fullWidthDigits`), as addresses in Japan often need.
    public var fullWidthDigits = false
    /// A space after Japanese text is full-width (`Settings.fullWidthSpace`).
    public var fullWidthSpace = false
    var digitsFullWidth: Bool { japaneseEnabled && fullWidthDigits && policy.fullWidth }
    /// Esc showed the current phrase's kana instead (the next Esc switches language as usual).
    var liveSuppressed = false
    var liveCache: (kana: String, candidate: ConversionCandidate?)?
    /// What live conversion keeps on screen after Delete, as macOS's does: the clauses before the
    /// last as they were shown (`prefix`, a conversion of the first `prefixLength` kana of
    /// `reading`), the rest as kana. Only while the reading stays `reading`: a letter that
    /// completes a kana converts the whole phrase again.
    var liveKept: (prefix: String, prefixLength: Int, reading: String)?

    /// Where a fix dropped for its mark (`markLanded`) was, and what the field held around it:
    /// positions only, for the log.
    public var fixingNote: String?

    /// Full-width openers not closed yet in this sentence, so ) ] } close them full-width
    /// after an English word too.
    var openBrackets: [Character] = []
    /// The user's text replacements (shortcut → phrases, System Settings → Keyboard; a shortcut
    /// may be there more than once). A word whose reading is a shortcut shows that way, so the app
    /// replaces it on Space as it would with the system's input; a Japanese one also offers every
    /// phrase as the first candidates.
    public var replacements: [String: [String]] = [:]

    /// Splits English words out of a Japanese phrase (google in kyouhagoogledekensaku), only
    /// where Japanese is on, as `converter`.
    public var segmenter: JapaneseSegmenter? { japaneseEnabled ? japaneseSegmenter : nil }
    private var japaneseSegmenter: JapaneseSegmenter?

    /// The last decision and what it was made from, for the settings window's typing test.
    public struct Trace: Sendable {
        public let keys: String
        public let previous: Language?
        public let decision: Decision
        /// Still being typed (the preview) rather than committed.
        public let partial: Bool
    }
    public internal(set) var lastTrace: Trace?

    /// The last correction handed to the learning engine, for the word being typed or just
    /// committed: going back and forth (Space, Esc, Space while converting) is one correction.
    var lastRecorded: (keys: String, language: Language)?

    public init(engine: DictionaryEngine, policies: AppPolicies = AppPolicies(),
                converter: JapaneseConverter? = nil, japaneseEnabled: Bool = false, liveConversion: Bool = false,
                returnConfirmsOnly: Bool = true, fixSlips: Bool = false, koreanEnabled: Bool = true,
                fixPreviousWord: Bool = false) {
        self.engine = engine
        self.policies = policies
        policy = policies.defaultPolicy
        japaneseConverter = converter
        japaneseDefault = japaneseEnabled
        koreanDefault = koreanEnabled
        self.liveConversion = liveConversion
        self.returnConfirmsOnly = returnConfirmsOnly
        self.fixSlips = fixSlips
        self.fixPreviousWord = fixPreviousWord
        if japaneseEnabled || policies.turnsJapaneseOn, let model = JapaneseModel.shared {
            japaneseSegmenter = JapaneseSegmenter(english: EnglishModel.shared, japanese: model)
        }
    }

    /// A new text field became active: pick its app's policy and forget the sentence context.
    public func activate(app bundleIdentifier: String?) {
        closeFlipWindow()
        // Coming back to the same terminal leaves vim in whatever mode it was.
        if bundleIdentifier != app { vimMode = nil }
        app = bundleIdentifier
        policy = policies.policy(for: bundleIdentifier)
        previousLanguage = nil
        passedRun = nil
        if fixing != nil { conversion = nil } // a fixed word's conversion goes with the fix
        fixing = nil
        recent.removeAll()
        paused = false
        resetRun()
    }

    /// Pauses or resumes Araso in this text field; what was being typed goes in first.
    public func togglePause(client: TextClient?) {
        if !paused { commit(client: client) }
        paused.toggle()
        previousLanguage = nil
        resetRun()
    }

    /// Vim's mode, from `Araso --vim` (the caller checks it came from this app).
    public func vimChanged(to signal: VimSignal, client: TextClient?) {
        if signal == .normal, vimMode != .normal {
            commit(client: client)
            previousLanguage = nil
            resetRun()
        }
        vimMode = signal == .off ? nil : signal
    }

    /// Whether keys currently go straight to vim (normal, visual or command-line mode).
    public var inVimNormalMode: Bool { vimMode == .normal }

    /// The mode vim last reported here, for the session that replaces this one when a setting
    /// changes: vim says nothing again until its next mode change.
    public var vimSignal: VimSignal? { vimMode }

    /// `handle` for a key typed with Caps Lock on or off. The letter comes in the case Shift alone
    /// gives it (the controller's job), so a word reads the same either way (GKAUS is 하면); what
    /// the word puts in the field goes through `cased`. Caps Lock changing inside a word commits
    /// what came before, and a new word starts.
    public func handle(_ key: Key, client: TextClient, capsLock: Bool) -> Bool {
        if capsLock != capsWord, startsOrExtendsWord(key, client) {
            // What came before goes in as it was shown, a candidate being chosen too, under the old
            // state; then the new word takes the new one.
            if !keys.isEmpty || conversion != nil { commit(client: cased(client)) }
            if keys.isEmpty, conversion == nil { capsWord = capsLock }
        }
        return handle(key, client: cased(client))
    }

    /// A letter, or a 3-set digit or symbol key whose jamo goes on with the word (`handle` makes
    /// it a letter).
    private func startsOrExtendsWord(_ key: Key, _ client: TextClient) -> Bool {
        switch key {
        case .letter: return true
        case .printable(let ch): return printableContinuesWord(ch, client)
        default: return false
        }
    }

    /// On 3-set a digit or symbol key with a jamo goes on with the word where the jamo fits
    /// (갔 is kf2, 밥 starts on ;); elsewhere it is the symbol. Not in a URL or path, though the
    /// word itself doesn't make one: 밝 is ;f@, not an address.
    private func printableContinuesWord(_ ch: Character, _ client: TextClient) -> Bool {
        typesSebeolsik && heldBoundary == nil && (keys.isEmpty || !inURLRun)
            && KoreanLayout.current.continuesWord(keys, with: ch, afterDigit: afterDigit, knows: KoreanModel.shared.knowsSyllableIncludingRare)
            && !Self.hasURLMarker(run(client))
    }

    /// The field as the word being typed sees it: through `CapsLockClient` when Caps Lock was on.
    public func cased(_ client: TextClient) -> TextClient {
        capsWord ? CapsLockClient(client) : client
    }

    /// Handles a key while typing, converting, or fixing a word. Returns true when it was consumed;
    /// false leaves the key to the app, even if a word was committed first.
    public func handle(_ key: Key, client: TextClient) -> Bool {
        // A switch key just changed the word being typed: as in kanji conversion, ←/→ then change how
        // much of it is fixed (`startFixingTyped`). Before that, ← puts the word in and goes to the app.
        let switched = readings != nil && !keys.isEmpty && conversion == nil
        let listed = readings // what a digit right after a switch picks from
        let arrow = key == .left || key == .right || key == .shiftLeft || key == .shiftRight
        readings = nil
        learned = nil
        guesses = nil
        fixedSlip = nil
        // After the clears: what this teaches is `learned`, the strip's note for this key.
        if let deferred = fixAfterArrow { fixAfterArrow = nil; learnUnmarked(deferred.commit) }
        let inKoreanSymbols = afterKoreanSymbol
        afterKoreanSymbol = false
        guard policy.enabled, !paused else { return false }
        if vimMode == .normal {
            // Vim's normal mode: every key is a command. ⇧Esc is the way out if vim's last word
            // was lost (Vim not seeing the terminal's focus change): it only says "decide words".
            if key == .cycle { vimMode = nil; return true }
            previousLanguage = nil
            resetRun()
            return false
        }
        if key == .up || key == .down, let listed, conversion == nil, listApplies(client) {
            return stepReadings(listed, down: key == .down, client)
        }
        if fixing != nil, key == .guess { return true } // guesses are for the word just committed, not a fix
        if fixing != nil { return handleFixing(key, client: client) } // ⇧Space confirms it first, as any key
        if guessing != nil, let handled = handleGuessing(key, client: client) { return handled }
        if key == .guess { return koreanEnabled ? openGuesses(client) : true } // only Korean words are guessed
        if key == .shiftSpace {
            // With nothing being typed, the other width: full-width unless Space already types that.
            guard keys.isEmpty, conversion == nil, japaneseEnabled, policy.fullWidth else {
                return handle(.printable(" "), client: client)
            }
            closeFlipWindow()
            if fullWidthSpace && previousLanguage == .japanese { noteRun(" "); return false } // the app types " "
            client.insertText("　", replacing: nil)
            noteRun("　")
            return true
        }
        if key == .shiftLeft || (switched && arrow), startFixingTyped(client) {
            return handleFixing(key == .shiftLeft ? .left : key, client: client) // ⇧← starts it cut, as ← does
        }
        if conversion != nil { return handleConverting(key, client: client) }
        if case .printable(let ch) = key, printableContinuesWord(ch, client) {
            return handle(.letter(ch), client: client)
        }
        // On 3-set a key with a digit or symbol there (⇧B ?, ⇧/ !, ⇧L 3, [ () types it right after
        // a Korean word and after the symbols that follow one; anywhere else it is QWERTY's (Bob),
        // also after Hangul with stray jamo (kgb, 그ㅜ), which isn't a word.
        if let typed = key.character, let symbol = Sebeolsik.symbol(for: typed), typesSebeolsik,
           !inURLRun, keys.isEmpty ? inKoreanSymbols
               : heldBoundary.map { $0 != " " && currentLanguage() == .korean } ?? (currentLanguage() == .korean && readsAsKoreanWord()) {
            if heldBoundary != nil { commit(client: client) } // the held word and its symbol go in, then this one
            typeKoreanSymbol(symbol, typed: typed, client)
            return true
        }

        if case .printable = key, keys.isEmpty {} else { afterDigit = false }
        switch key {
        case .letter, .printable, .escape, .cycle: break
        default: passedRun = nil
        }
        // Esc switches languages where it is a switch key (and no reporting vim owns it); the
        // other switch keys arrive as `.cycle` only where they are chosen.
        let switchesLanguage = key == .cycle || (key == .escape && policy.switchKeys.contains(.escape) && vimMode == nil)
        if switchesLanguage, keys.isEmpty { adoptAppCapitals(client) }
        switch key {
        case .letter: fixFirstWord(client)
        case .printable(let ch) where ch != " " && listed == nil: fixFirstWord(client)
        default: break
        }
        let pending = lastCommit
        lastCommit = nil
        // Return in the readings a switch key just listed keeps the one shown, as in the candidate
        // window, and the list closes: the word just committed stays as it now reads (←/→ then move
        // the caret), the word being typed is confirmed so (`pickTyped`), whatever `returnConfirmsOnly`
        // says. The app gets no Return: the list was the candidate window.
        if key == .enter, let listed, conversion == nil {
            if keys.isEmpty, let pending {
                lastCommit = pending
                return true
            }
            if !keys.isEmpty, listed.languages.indices.contains(listed.selected) {
                pickTyped(listed.languages[listed.selected], client: client)
                return true
            }
        }
        // A digit right after a switch key changed the word just committed (or one switched in place):
        // that reading of the list, numbered under it, as in the candidate window, which then closes:
        // ←/→ move the caret, as after any word.
        if case .printable(let ch) = key, keys.isEmpty, let pending, let listed, listed.numbered,
           let n = ch.wholeNumberValue, n >= 1, n <= listed.languages.count,
           pickCommitted(listed.languages[n - 1], pending, client: client) {
            return true
        }
        // A digit right after a switch key changed the word being typed: that reading, and the word is
        // confirmed (`pickTyped`), as a digit in the candidate window picks and goes on.
        if case .printable(let ch) = key, !keys.isEmpty, conversion == nil, fixing == nil, let listed, listed.numbered,
           let n = ch.wholeNumberValue, n >= 1, n <= listed.languages.count {
            pickTyped(listed.languages[n - 1], client: client)
            return true
        }
        if switchesLanguage, keys.isEmpty, let pending {
            if let changed = cycle(pending, client: client) {
                lastCommit = changed
                readings = readings(of: changed.keys, as: changed.language, decided: changed.decided, digitBefore: changed.digitBefore)
                readings?.numbered = true
                return true
            }
        }
        // Delete right after a word was fixed at its end (`slipFix`): the fix is undone, the boundary
        // stays, and the word reads as the engine had it. Left so, it is learned when the window
        // closes; deleted further, it isn't.
        if key == .delete, keys.isEmpty, let pending, let fixed = pending.fixedTo, pending.guessed == fixed,
           !pending.boundary.isEmpty, let undone = undoFix(pending, client: client) {
            lastCommit = undone
            return true
        }
        // Delete right after the commit: the app takes back the space or punctuation, and the
        // word itself can still be changed (Space before looking, then Delete and Esc).
        if key == .delete, keys.isEmpty, let pending, !pending.boundary.isEmpty {
            lastCommit = pending.withoutBoundary
            noteDeleted()
            return false
        }
        // ←/→ right after a switch key changed the word just committed: as for the word being typed,
        // it becomes the fix as it now reads, and the arrow goes on to it (`startFixingCommitted`).
        if arrow, keys.isEmpty, listed != nil, let pending {
            if startFixingCommitted(pending, client) { return handleFixing(key == .shiftLeft ? .left : key, client: client) }
            if key == .left || key == .right, deferFixing(pending, right: key == .right, client) {
                return false // the app moves the caret first
            }
        }
        // More symbols, digits or a space right after a word a symbol or digit ended (`world. `,
        // `world?! `, `utf-8`, `dkssud12`): the window stays open over them, so a switch key still
        // changes the word, as after `world `. Up to the first space. Not where the key is the input
        // method's own (Japanese symbols, digits and full-width space after Japanese, a closing
        // bracket, a URL), which goes on as after any word.
        if case .printable(let ch) = key, ch == " " || ch.isNumber || Self.isBoundarySymbol(ch), keys.isEmpty, let pending,
           pending.inLine == nil, let end = pending.boundary.last, !end.isWhitespace,
           !Self.hasURLMarker(run(client) + String(ch)), !closesFullWidth(ch),
           previousLanguage != .japanese || (ch == " " && !(fullWidthSpace && japaneseEnabled && policy.fullWidth)) {
            lastCommit = pending.followed(by: ch)
            passedRun = nil
            afterDigit = ch.isNumber
            afterKoreanSymbol = inKoreanSymbols && ch != " "
            noteRun(String(ch))
            return false // the app types it
        }
        if var pending {
            // Deleted into, a word whose fix was undone is being typed again, not left as it is.
            if key == .delete, pending.fixedTo != nil { pending.learns = false }
            finalize(pending)
        }
        if switchesLanguage, keys.isEmpty, let run = passedRunBeforeCaret(client) {
            passedRun = nil
            startSymbol(run.text, client, replacing: run.range)
            return true
        }
        // Only a switch key proper: an Esc after the flip window is more often the app's (a popup, vim).
        if key == .cycle, keys.isEmpty, startFixing(client) { return true }
        if key == .cycle, keys.isEmpty, switchInPlace(client) { return true }

        switch key {
        case .letter(let ch):
            if heldBoundary != nil { commit(client: client) } // the held word goes in with its boundary; a new word starts
            // A symbol on its own is confirmed by the next word, which is judged by itself.
            if !keys.isEmpty, keys.allSatisfy({ RomajiComposer.symbols[$0] != nil }),
               !(typesSebeolsik && keys.allSatisfy({ Sebeolsik.jamo(for: $0) != nil })) {
                commit(client: client) // (3-set's ; is ㅂ, a word on its way)
            }
            if keys.isEmpty { // a new word
                lastRecorded = nil
                switchedKeys = nil
                switchLearned = false
                liveSuppressed = false
                liveKept = nil
                let cursor = client.selectedRange()
                afterNumberInJapanese = japaneseEnabled && previousLanguage == .japanese
                    && passedRun?.text.last?.isNumber == true && cursor.location != NSNotFound
                    && passedRunRange(endingAt: cursor.location, client) != nil
                let before = run(client)
                inURLRun = Self.hasURLMarker(before)
                startsAfterHangul = before.last.map(Self.isHangul) ?? true
                hangulBefore = inURLRun ? "" : String(before.reversed().prefix { ("가"..."힣").contains($0) }.reversed())
                digitBefore = !inURLRun && before.last.map { $0.isASCII && $0.isNumber } == true
            }
            addedNMarker = false
            pinned = nil
            learnSwitchBeforeMore()
            keys.append(ch)
            updatePreview(client)
            return true

        case .delete:
            if heldBoundary != nil {
                // Only the boundary comes back; the word is still there to be changed.
                heldBoundary = nil
                updatePreview(client)
                return true
            }
            guard !keys.isEmpty else {
                // The app deletes the selection, or the character before the caret: the words from
                // there on aren't where they were.
                let selection = client.selectedRange()
                if selection.location != NSNotFound {
                    forgetRecent(from: selection.length > 0 ? selection.location : max(0, selection.location - 1))
                }
                noteDeleted()
                return false
            }
            let shown = forced ?? pinned ?? previewLanguage
            if forced == nil { pinned = shown }
            switch shown {
            case .japanese where isLive: deleteLive(deleteKana)
            case .japanese: deleteKana()
            case .korean: deleteJamoOrSyllable()
            default: keys.removeLast()
            }
            addedNMarker = false
            if keys.isEmpty { forced = nil; forcedByUser = false; pinned = nil; syllableStart = nil }
            updatePreview(client)
            return true

        case .escape, .cycle:
            // A chosen ⇧Esc is Araso's own: with nothing to change it goes nowhere, rather than
            // reaching the app as an Esc (in a terminal, Claude Code's "cancel the draft").
            guard !keys.isEmpty else { return key == .cycle }
            // A live-converted phrase goes back to its kana first, also with an Esc that isn't a
            // switch key, as in macOS's live conversion (not inside vim: Esc is vim's there). Only
            // with a conversion on screen: a phrase showing its kana anyway (たけ, whose first
            // candidate is the kana) switches or cancels at once, not after a press that changes nothing.
            if isLive, (forced ?? previewLanguage) == .japanese, switchesLanguage || vimMode == nil,
               japaneseDisplay() != japaneseReading(partial: true) {
                liveSuppressed = true
                updatePreview(client)
                return true
            }
            // Kana on screen: the app's Esc cancels the phrase, as in macOS's Japanese input,
            // rather than committing it and closing a window in the app.
            if !switchesLanguage, vimMode == nil, (forced ?? previewLanguage) == .japanese {
                cancelComposition(client)
                return true
            }
            guard switchesLanguage else {
                // The app's Esc: the word goes in as shown, then the app gets the key.
                commit(client: client)
                return false
            }
            // Cycle from what the user sees.
            let shown = forced ?? pinned ?? previewLanguage ?? decide(partial: true).language
            let next = shown.next(for: keys, japanese: japaneseEnabled, korean: koreanEnabled, splits: engineSplits(keys, digitBefore: digitBefore))
            // The only reading there is (English, with Korean and Japanese off): nothing changed, so
            // nothing is corrected, and a word remembered for where Korean is on stays so.
            guard next != shown else { return true }
            forced = next
            pinned = nil
            forcedByUser = true
            if next != .japanese { dropNMarker() }
            switchedKeys = keys // after the n marker went: the keys the word goes on from
            switchLearned = false
            updatePreview(client)
            readings = readings(of: keys, as: next, decided: committedLanguage(), digitBefore: digitBefore) { _, language in self.rendering(as: language) }
            // Numbered, a digit picking one, except on 3-set, whose digit keys are jamo of the word.
            readings?.numbered = !typesSebeolsik
            return true

        case .printable(let ch):
            if let held = heldBoundary {
                // A held word is still the word being typed: Space on it in Japanese (after a switch)
                // converts, as it would have before; the held space was never a Japanese one. A held
                // symbol ended the word for good: Space then commits it, no conversion.
                if ch == " ", held == " ", currentLanguage() == .japanese, converter != nil {
                    heldBoundary = nil
                    startConversion(client)
                    return true
                }
                commit(client: client) // the held word goes in with its boundary; the key follows as after any commit
            }
            if keys.isEmpty {
                defer { afterDigit = ch.isNumber }
                // Inside a URL or path symbols stay half-width, whatever came before: ほ@gmail.com.
                if Self.hasURLMarker(run(client) + String(ch)) {
                    passedRun = nil
                    noteRun(String(ch))
                    return false
                }
                if previousLanguage == .japanese {
                    if ch == " ", fullWidthSpace, japaneseEnabled, policy.fullWidth {
                        client.insertText("　", replacing: nil)
                        noteRun("　") // a space: the run ends, as after ⇧Space's
                        return true
                    }
                    // A number after Japanese text starts a Japanese word: １２３, ３がつ → ３月.
                    if ch.isASCII, ch.isNumber, digitsFullWidth {
                        startSymbol(String(ch), client)
                        return true
                    }
                }
                // After Japanese text a symbol is Japanese too (、。？！「」・…), underlined until Return
                // or the next word confirms it, as in a Japanese IME; Space shows its other forms.
                // Not inside a number (3.5, 10:30), but a bracket closes the way it was opened.
                if RomajiComposer.symbols[ch] != nil, (previousLanguage == .japanese && !afterDigit) || closesFullWidth(ch) {
                    startSymbol(String(ch), client)
                    return true
                }
                notePassed(ch, client)
                noteRun(String(ch))
                afterKoreanSymbol = inKoreanSymbols && ch != " "
                return false
            }
            // A symbol that makes the run a URL or path (ho@, www.) ends the word, half-width.
            let endsInURL = inURLRun || Self.hasURLMarker(run(client) + keys + String(ch))
            if japaneseEnabled, !endsInURL, belongsToJapanesePhrase(ch) {
                learnSwitchBeforeMore()
                keys.append(ch)
                // Digits don't read as anything: the phrase stays Japanese, as it was shown.
                if ch.isNumber, forced == nil { forced = .japanese; forcedByUser = false }
                updatePreview(client)
                return true
            }
            if !endsInURL, keepsInWord(ch) {
                learnSwitchBeforeMore()
                keys.append(ch) // k8s, utf-8, 안녕1: one word, read piece by piece (`SplittingEngine.decideJoined`)
                updatePreview(client)
                return true
            }
            if ch == " ", currentLanguage() == .japanese, converter != nil {
                startConversion(client)
                return true
            }
            if !endsInURL, closesFullWidth(ch) { // 日本語（English）
                commit(client: client)
                startSymbol(String(ch), client)
                return true
            }
            if policy.holdSpace, ch == " " || Self.isBoundarySymbol(ch) {
                // The word stays underlined with its boundary, shown as it would be committed (the
                // whole word's decision, not the last keystroke's preview), so a switch key still
                // changes it and Delete takes back the boundary. The next word commits both (see `heldBoundary`).
                let language = currentLanguage()
                if language != .japanese {
                    if forced == nil { pinned = language }
                    heldBoundary = ch
                    updatePreview(client)
                    afterKoreanSymbol = typesSebeolsik && language.sentenceLanguage == .korean
                        && ch != " " && !inURLRun
                    return true
                }
            }
            if ch == " ", !endsInURL, offerPhrases(client) { return true }
            let marked = client.markedRange()
            let location = marked.location != NSNotFound ? marked.location : client.selectedRange().location
            let previous = previousLanguage
            passedRun = nil
            let fix = slipFix(previous: previous)
            let word = finishWord()
            let language = fix == nil ? word.language : .korean, text = fix?.text ?? word.text
            // Only the word goes in; the app types the space or punctuation itself, as with the
            // system's Korean input. Handing over "word + space" for the space key made terminals
            // (Ghostty, which sends the key with its text) add a stray character.
            client.insertText(text, replacing: nil)
            lastCommit = Committed(keys: word.keys, decided: word.decided, committedAs: language,
                                   language: language, text: text + String(ch), boundary: String(ch),
                                   location: location, previous: previous, learns: !inURLRun,
                                   guessed: fix?.keys, fixedTo: fix?.keys, picked: word.picked, digitBefore: digitBefore)
            if fix != nil {
                replaceLastSentenceLanguage(.korean)
                fixedSlip = text
            }
            noteRun(text + String(ch))
            afterKoreanSymbol = typesSebeolsik && language.sentenceLanguage == .korean
                && ch != " " && !inURLRun
            return false

        case .enter:
            // Only confirming leaves the caret where it was: what is typed next goes on from the word.
            var confirmed = false
            defer { if !confirmed { noteRun("\n") } }
            recent.removeAll() // a new line: the words before it can't be fixed any more
            guard !keys.isEmpty else { return false }
            // Like a Japanese IME, Return on an underlined word only confirms it; the next Return
            // is the app's. Passed on (the setting off), terminals and web chats may still drop a
            // Return that ended a composition. A Japanese phrase is only confirmed either way.
            let japanese = currentLanguage() == .japanese
            let marked = client.markedRange()
            let location = marked.location != NSNotFound ? marked.location : client.selectedRange().location
            confirmed = returnConfirmsOnly || japanese
            if confirmed, confirmTyped(client) { return true }
            commit(client: client)
            return confirmed

        case .katakana, .hiragana:
            // Only for a Japanese phrase; otherwise ⌃K/⌃J stay the app's shortcuts.
            if heldBoundary != nil { commit(client: client); return false } // a held word is done: the shortcut is the app's
            guard !keys.isEmpty, japaneseEnabled, forced == .japanese || previewLanguage == .japanese else {
                commit(client: client)
                return false
            }
            wordEnds(as: .japanese, engineChoice: committedLanguage())
            showKanaForms(key == .katakana, client: client)
            return true

        case .up, .down, .left, .right, .shiftLeft, .shiftRight, .other:
            commit(client: client)
            previousLanguage = nil
            resetRun()
            return false

        case .shiftSpace: // handled above
            return false

        case .guess: // handled above
            return true
        }
    }

    /// The ⌘ key went down (Ctrl on Windows and Linux). The word being typed goes in now, a held
    /// word with its boundary, before the shortcut: an app that acts on the shortcut itself never
    /// shows the input method the key (Ghostty's ⌘V and ⌘⌫ are its own keybindings), so it pasted
    /// over the underlined word, and its ⌘⌫ (a line delete there) skipped that word for the text
    /// before it (the underlined word wasn't text to it yet). The price is a ⌘ pressed and let go
    /// mid-word: the letters after it start a new word. With nothing being typed a ⌘ changes
    /// nothing, as before: the flip window stays open for the switch key. With `heldWordOnly` a
    /// word without a boundary keeps composing: on Windows and Linux the shortcut reaches the text
    /// service (or the fcitx5 addon) as a key and `.other` puts the word in first, so there is
    /// nothing to fix and a Ctrl let go on its own (AltGr sends a virtual left Ctrl) would only
    /// split the word. As after any shortcut, what comes next isn't known (the paste never reaches
    /// the input method either), so the run is read again from the field. Returns whether a word
    /// went in: the caller redraws the strip only then, or a ⌘ that changed nothing would start the
    /// learned capsule over. With `heldWordOnly` false, a fix in progress is confirmed too.
    /// `switching`: the ⌘ may be a switch key's (`AppPolicy.commandSwitches`), so the word being
    /// typed only goes in as Return confirms it, the word just committed, which the switch key then
    /// changes, a held one with its boundary and live conversion's kanji to its kana first. Not a
    /// conversion, which goes in as before any shortcut.
    @discardableResult
    public func commandPressed(client: TextClient, heldWordOnly: Bool, switching: Bool = false) -> Bool {
        if heldWordOnly, heldBoundary == nil { return false }
        guard !keys.isEmpty || conversion != nil || fixing != nil || guessing?.marked == true else { return false }
        readings = nil // as on any key: the strip is synced right after this
        learned = nil
        guesses = nil
        fixedSlip = nil
        let live = isLive && conversion == nil && (forced ?? previewLanguage) == .japanese
            && japaneseDisplay() != japaneseReading(partial: true)
        if switching, !keys.isEmpty, conversion == nil, fixing == nil, confirmTyped(client, held: true) {
            if live, lastCommit?.committedAs == .japanese { lastCommit?.kanaFirst = true }
        } else {
            commit(client: client)
        }
        previousLanguage = nil
        resetRun()
        return true
    }

    /// Commits whatever is in progress as-is (focus change, shortcut, deactivation).
    public func commit(client: TextClient?) {
        if fixing != nil { return confirmFixing(client: client) }
        if let client { settleMarkedGuess(client) }
        closeFlipWindow()
        if let conversion, conversion.language != .japanese { return commitPhrase(client: client) }
        if let conversion {
            client?.insertText(conversion.display, replacing: nil)
            noteRun(conversion.display)
            noteBrackets(in: conversion.display)
            learnConversion(conversion.current, for: conversion.kana)
            self.conversion = nil
            keys = ""
            pushSentenceLanguage(.japanese)
            return
        }
        guard !keys.isEmpty else { heldBoundary = nil; return }
        let held = (boundary: heldBoundary, typed: heldTyped) // a held word goes in with its space or symbol
        heldBoundary = nil
        let word = finishWord()
        let boundary = (word.language == .korean ? held.boundary : held.typed ?? held.boundary).map(String.init) ?? ""
        client?.insertText(word.text + boundary, replacing: nil)
        noteRun(word.text + boundary)
    }

    /// The keys make whole syllables, or jamo on their own (ㅎㅎ, and ㅋㅋ on 0).
    private func readsAsKoreanWord() -> Bool {
        HangulComposer.compose(keys: keys).map { $0.strayJamo.isEmpty || $0.isJamoAbbreviation } == true
    }

    /// 3-set's `symbol` for the key `typed`, after a Korean word: the word goes in with it, and a
    /// switch key right after takes both back to the keys as typed (지냈어? → ldhr2jtB). After the
    /// symbols that follow the word, it goes in alone.
    private func typeKoreanSymbol(_ symbol: Character, typed: Character, _ client: TextClient) {
        afterKoreanSymbol = true
        afterDigit = symbol.isNumber // ⇧L⇧H is 30, and 0 after it a digit too
        passedRun = nil
        if policy.holdSpace, !keys.isEmpty, Self.isBoundarySymbol(symbol) {
            // Held as a symbol QWERTY types would be (see `heldBoundary`), so a switch key still
            // changes it where the app can't give a committed word back (Ghostty).
            if forced == nil { pinned = .korean }
            heldBoundary = symbol
            heldTyped = typed
            updatePreview(client)
            return
        }
        if keys.isEmpty {
            client.insertText(String(symbol), replacing: nil)
            noteRun(String(symbol))
            return
        }
        let marked = client.markedRange()
        let location = marked.location != NSNotFound ? marked.location : client.selectedRange().location
        let previous = previousLanguage
        let word = finishWord()
        let text = word.text + String(symbol)
        // Not left for the app to type as with QWERTY's symbols: its key types something else.
        client.insertText(text, replacing: nil)
        lastCommit = Committed(keys: word.keys, decided: word.decided, committedAs: word.language,
                               language: word.language, text: text, boundary: String(symbol),
                               location: location, previous: previous, typedBoundary: String(typed))
        noteRun(text)
    }

    /// Drops the word being typed: nothing goes in, as when Delete takes its last key.
    private func cancelComposition(_ client: TextClient) {
        keys = ""
        heldBoundary = nil
        forced = nil
        forcedByUser = false
        pinned = nil
        syllableStart = nil
        addedNMarker = false
        liveSuppressed = false
        liveKept = nil
        updatePreview(client)
    }

    /// Commits what's in progress after the caret was moved elsewhere (a click; the app asks):
    /// the next word doesn't continue the previous sentence.
    public func commitForNewContext(client: TextClient?) {
        commit(client: client)
        previousLanguage = nil
        resetRun()
    }

    /// Commits candidate `index` of the open conversion (e.g. clicked in the candidate window).
    public func choose(_ index: Int, client: TextClient) {
        guard var conversion, conversion.candidates.indices.contains(index) else { return }
        conversion.selected = index
        if var fixing {
            // A word fixed in the line: picked there, the line around it kept.
            guard markLanded(fixing, Self.uncased(client)) else { return confirmFixing(client: client) }
            _ = pickInFix(conversion, &fixing, Self.uncased(client))
            return
        }
        self.conversion = conversion
        commitCandidate(client: client)
    }
}
