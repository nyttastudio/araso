import Foundation

/// Character 4-gram language model (Witten-Bell interpolated down to bigrams) plus a word list
/// with how common each word is, from SCOWL (Data/english_words.txt: word<TAB>level, 10 = most common … 60).
///
/// With Norwegian in `latinLanguages` the Latin side is `norwegianModel`: the same English, plus
/// the words of Data/norwegian_words.txt (a level by frequency, 10 to 50), æ ø å as letters and
/// Norwegian inflections. The English n-grams stay the English ones, so an English word or a
/// stranger scores as it always did; a listed Norwegian word, or one with æ ø å, also gets the
/// score of n-grams trained on Norwegian, and the better of the two counts (`averageLogProbability`).
/// Japanese segmentation inside a romaji phrase knows English only (`base`): a Norwegian word
/// typed as a whole is Latin, Norwegian on, even with Japanese on (redde stays redde, not れっで).
public final class EnglishModel: @unchecked Sendable {
    /// Letter n-grams over an alphabet of `n` symbols: 0 = word boundary, then the letters.
    struct NGrams {
        let n: Int
        private var fourgrams: [Float]
        private var fourContexts: [Float]
        private var trigrams: [Float]
        private var triContexts: [Float]
        private var bigrams: [Float]
        private var biContexts: [Float]
        private let smoothing: Float = 0.5

        init(n: Int) {
            self.n = n
            fourgrams = [Float](repeating: 0, count: n * n * n * n)
            fourContexts = [Float](repeating: 0, count: n * n * n)
            trigrams = [Float](repeating: 0, count: n * n * n)
            triContexts = [Float](repeating: 0, count: n * n)
            bigrams = [Float](repeating: 0, count: n * n)
            biContexts = [Float](repeating: 0, count: n)
        }

        /// Counts one word's letters (their codes, 1..<n) and its end.
        mutating func add(_ codes: [Int]) {
            var a = 0, b = 0, c = 0
            for d in codes + [0] {
                bigrams[c * n + d] += 1
                biContexts[c] += 1
                let bc = b * n + c
                trigrams[bc * n + d] += 1
                triContexts[bc] += 1
                let abc = a * n * n + bc
                fourgrams[abc * n + d] += 1
                fourContexts[abc] += 1
                (a, b, c) = (b, c, d)
            }
        }

        /// Average natural-log probability per symbol (letters + end marker): Laplace-smoothed
        /// character 3-grams (preserving exact scale across short keys, identifiers, and slip checks),
        /// refined on 5+ letter lowercase tokens by a bounded character 4-gram adjustment.
        /// Real English words land around -1.8…-2.4; keyboard mash around -3.5 or lower.
        func averageLogProbability(_ codes: [Int], hasUpper: Bool) -> Double {
            let letters = codes.count
            guard letters > 1 else { return -10 }
            var a = 0, b = 0, c = 0
            var total3: Double = 0
            var total4: Double = 0
            for d in codes + [0] {
                let bc = b * n + c
                let p3 = (trigrams[bc * n + d] + smoothing) / (triContexts[bc] + smoothing * Float(n))
                total3 += log(Double(p3))
                let abc = a * n * n + bc
                let p4 = (fourgrams[abc * n + d] + smoothing) / (fourContexts[abc] + smoothing * Float(n))
                total4 += log(Double(p4))
                (a, b, c) = (b, c, d)
            }
            let avg3 = total3 / Double(letters + 1)
            guard letters >= 5, !hasUpper else { return avg3 }
            let avg4 = total4 / Double(letters + 1)
            let delta = max(-0.25, min(0.25, 0.35 * (avg4 - avg3)))
            return avg3 + delta
        }
    }

    // Symbols: 0 = word boundary, 1...26 = a...z
    private static let symbols = 27
    private let englishGrams: NGrams
    /// The Norwegian model's own n-grams, over a–z and æ ø å (`LatinLayout.extraLetters`),
    /// trained on the Norwegian words of level 40 and under; nil in the English model.
    private let norwegianGrams: NGrams?
    /// SCOWL level of each word (lowercase, letters only); in the Norwegian model the Norwegian
    /// words too, a word in both at the lower level.
    private let levels: [String: Int]
    /// The Norwegian words alone (lowercase), for what only they decide: the Norwegian n-grams
    /// and inflections.
    private let norwegianLevels: [String: Int]
    /// The Norwegian words a guessed inflection may grow from: the Norwegian words that aren't
    /// English ones too. kit + te and google + de are no Norwegian words (the list has the real
    /// inflections, bilen and kjøpte, as words of their own).
    private let norwegianStems: [String: Int]
    /// SCOWL level of apostrophized forms (`don't`, `clem's`), matched when typed with `'`.
    private let apostropheLevels: [String: Int]
    /// The levels a guessed inflection may take from its stem: the list's own, not `commonWords`
    /// (nil: `levels`).
    private let stemLevels: [String: Int]?

    /// Whether this is the Norwegian model: Norwegian words, æ ø å and inflections count.
    public let norwegian: Bool

    /// Words up to this level count as English words (a score floor, protection from kana).
    public static let knownLevel = 50
    /// Words up to this level are everyday English (you, sense, machine, for, got).
    public static let commonLevel = 20
    /// Level given to `commonWords` (tech terms and slang SCOWL lacks): known, not "common".
    static let extraLevel = 35
    /// Norwegian words of this level and under train the Norwegian n-grams (the rest is the
    /// list's rarer tail).
    static let norwegianSpellingLevel = 40
    /// Letter n-grams come from this list when it's there (macOS ships it): its 235k words
    /// separate English spelling from Korean keys better than SCOWL's 125k (measured).
    public static let spellingListPath = "/usr/share/dict/words"

    /// macOS's list, else the same list shipped with Araso (Data/english_spelling.txt, web2, which
    /// Windows doesn't have): without it English scores differently and Japanese loses words.
    public static var spellingList: String? {
        FileManager.default.fileExists(atPath: spellingListPath) ? spellingListPath : Resources.englishSpelling?.path
    }

    /// Loading the word lists takes a moment; share one instance of each.
    public static let english = EnglishModel(listURL: Resources.englishWords, spellingPath: spellingList)
    public static let norwegianModel = EnglishModel(listURL: Resources.englishWords, norwegianURL: Resources.norwegianWords,
                                                    spellingPath: spellingList)
    /// The languages read from the keys as typed (`Settings.latinLanguages`): set from the
    /// settings when the input method loads. Norwegian in it picks `norwegianModel`.
    nonisolated(unsafe) public static var languages: Set<LatinLanguage> = [.english]
    /// For a test (or a tool) that decides with one model without touching `languages`.
    @TaskLocal public static var override: EnglishModel?
    /// The model in use.
    public static var shared: EnglishModel { override ?? (languages.contains(.norwegian) ? norwegianModel : english) }

    /// The English model under this one: what Japanese segmentation reads Latin words with, so
    /// that googlede is google + で whatever `languages` says.
    public var base: EnglishModel { norwegian ? Self.english : self }

    /// Acronyms people write (RNA, GMT, WYSIWYG; SCOWL, Data/english_acronyms.txt), in capitals.
    public static let acronyms: Set<String> = {
        guard let url = Resources.englishAcronyms, let text = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("Araso: English acronym list missing")
            return []
        }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
    }()

    /// From a word<TAB>level file; a missing file leaves only `commonWords` (logged). N-grams
    /// are trained on `spellingPath`'s words when it can be read, otherwise on the list. A
    /// `norwegianURL` (same format) makes the Norwegian model: its words join the list (a word in
    /// both takes the lower level) and train the Norwegian n-grams.
    public convenience init(listURL: URL?, norwegianURL: URL? = nil, spellingPath: String? = nil,
                            extraWords: [String] = EnglishModel.commonWords) {
        func read(_ url: URL?, _ name: String) -> [String: Int] {
            var levels: [String: Int] = [:]
            if let url, let text = try? String(contentsOf: url, encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    let parts = line.split(separator: "\t")
                    if parts.count == 2, let level = Int(parts[1]) { levels[String(parts[0])] = level }
                }
            }
            if levels.isEmpty { NSLog("Araso: %@ word list missing (%@)", name, url?.path ?? "nil") }
            return levels
        }
        var levels = read(listURL, "English")
        let englishWords = Set(levels.keys.map { $0.lowercased() } + extraWords.map { $0.lowercased() })
        let norwegianWords = norwegianURL.map { read($0, "Norwegian") }
        levels.merge(norwegianWords ?? [:], uniquingKeysWith: min)
        let listed = levels
        for word in extraWords {
            let w = word.lowercased()
            let target = Self.everydayTechWords.contains(w) ? Self.commonLevel : Self.extraLevel
            levels[w] = min(levels[w] ?? target, target)
        }
        let spelling = spellingPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .split(whereSeparator: \.isNewline).map { $0.lowercased() }
        self.init(levels: levels, spelling: spelling.map { $0 + extraWords }, stems: listed, norwegian: norwegianWords,
                  englishWords: englishWords)
    }

    /// For tests: these words at a middle level.
    public convenience init(words list: [String]) {
        self.init(levels: Dictionary(list.map { ($0.lowercased(), Self.extraLevel) }, uniquingKeysWith: min))
    }

    private static let contractionPossessives: Set<String> = [
        "it's", "let's", "that's", "what's", "who's", "where's", "there's", "here's", "how's", "he's", "she's", "one's",
    ]

    /// `norwegian`: the Norwegian words (lowercase, level) that make this the Norwegian model;
    /// `englishWords`: the English list, whose words are no stems of guessed Norwegian inflections.
    public init(levels raw: [String: Int], spelling: [String]? = nil, stems: [String: Int]? = nil,
                norwegian norwegianWords: [String: Int]? = nil, englishWords: Set<String> = []) {
        let norwegian = norwegianWords != nil
        self.norwegian = norwegian
        let n = Self.symbols
        let short = norwegian ? Self.shortWords.union(Self.norwegianShortWords) : Self.shortWords
        let isLetter: (Character) -> Bool = norwegian ? Self.isNorwegianLetter : { $0.isASCII && $0.isLetter }
        func normalized(_ raw: [String: Int]) -> (plain: [String: Int], apostrophe: [String: Int]) {
            var levels: [String: Int] = [:]
            var apostrophe: [String: Int] = [:]
            levels.reserveCapacity(raw.count)
            for (rawWord, level) in raw {
                let lower = rawWord.lowercased()
                if lower.contains("'") {
                    let stripped = lower.filter { $0 != "'" }
                    guard !stripped.isEmpty, stripped.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
                    apostrophe[lower] = min(apostrophe[lower] ?? level, level)
                    // Noun possessives (`clem's` → `clems`, `th's` → `ths`) only count at `knownLevel`
                    // (rare, yielding to Korean context), whereas true contractions (`don't`, `let's`)
                    // keep their stem's everyday level.
                    let unpunctuatedLevel = (!lower.hasSuffix("'s") || Self.contractionPossessives.contains(lower))
                        ? level : max(level, Self.knownLevel)
                    if stripped.count > 2 || short.contains(stripped) {
                        levels[stripped] = min(levels[stripped] ?? unpunctuatedLevel, unpunctuatedLevel)
                    }
                } else {
                    guard !lower.isEmpty, lower.allSatisfy(isLetter) else { continue }
                    // Many 1–2 letter list entries aren't words people type ("ra", "ko"); only real ones count.
                    if lower.count > 2 || short.contains(lower) {
                        levels[lower] = min(levels[lower] ?? level, level)
                    }
                }
            }
            return (levels, apostrophe)
        }
        let norm = normalized(raw)
        stemLevels = stems.map { normalized($0).plain }
        var english = NGrams(n: n)
        for word in spelling ?? Array(norm.plain.keys) {
            let scalars = word.unicodeScalars
            guard !scalars.isEmpty,
                  scalars.allSatisfy({ (65...90).contains($0.value) || (97...122).contains($0.value) }) else { continue }
            english.add(scalars.map { Int($0.value) >= 97 ? Int($0.value) - 96 : Int($0.value) - 64 })
        }
        englishGrams = english
        if let norwegianWords {
            let norwegianNorm = normalized(norwegianWords).plain
            norwegianLevels = norwegianNorm
            norwegianStems = norwegianNorm.filter { !englishWords.contains($0.key) }
            var grams = NGrams(n: n + LatinLayout.extraLetters.count)
            for (word, level) in norwegianNorm where level <= Self.norwegianSpellingLevel {
                let codes = word.compactMap(Self.norwegianCode)
                if codes.count == word.count { grams.add(codes) }
            }
            norwegianGrams = grams
        } else {
            norwegianLevels = [:]
            norwegianStems = [:]
            norwegianGrams = nil
        }
        self.levels = norm.plain
        self.apostropheLevels = norm.apostrophe
    }

    public var wordCount: Int { levels.count }

    /// A letter this model reads: a–z, and æ ø å in the Norwegian model, either case.
    public func isLetter(_ ch: Character) -> Bool {
        ch.isASCII && ch.isLetter || (norwegian && Self.isNorwegianLetter(ch))
    }

    /// A letter the model in use (`shared`) reads: a–z, and æ ø å with Norwegian on.
    public static func isLatinLetter(_ ch: Character) -> Bool {
        shared.isLetter(ch)
    }

    static func isNorwegianLetter(_ ch: Character) -> Bool {
        ch.isASCII && ch.isLetter || ch.lowercased().first.flatMap { extraCodes[$0] } != nil
    }

    private static let extraCodes: [Character: Int] = Dictionary(uniqueKeysWithValues:
        LatinLayout.extraLetters.enumerated().map { ($1, EnglishModel.symbols + $0) })

    /// A letter's code in the Norwegian n-grams: 1...26 for a–z (either case), then æ ø å; nil for
    /// anything else.
    private static func norwegianCode(_ ch: Character) -> Int? {
        if let code = extraCodes[ch] { return code }
        guard let lower = ch.lowercased().first, let code = extraCodes[lower] else {
            guard ch.unicodeScalars.count == 1, let v = ch.unicodeScalars.first.map({ Int($0.value) }) else { return nil }
            if v >= 97 && v <= 122 { return v - 96 }
            if v >= 65 && v <= 90 { return v - 64 }
            return nil
        }
        return code
    }

    /// Average natural-log probability per symbol (letters + end marker), by the English n-grams
    /// (`NGrams.averageLogProbability`). In the Norwegian model a listed Norwegian word (or an
    /// inflection of one) also scores by the Norwegian n-grams and the better score counts; a word
    /// with æ ø å scores by the Norwegian n-grams alone, since the English ones have no such letter.
    public func averageLogProbability(_ token: String) -> Double {
        var codes: [Int] = []
        var hasUpper = false
        for scalar in token.unicodeScalars {
            let v = Int(scalar.value)
            if v >= 97 && v <= 122 {
                codes.append(v - 96)
            } else if v >= 65 && v <= 90 {
                hasUpper = true
                codes.append(v - 64)
            }
        }
        let englishScore = englishGrams.averageLogProbability(codes, hasUpper: hasUpper)
        guard let norwegianGrams else { return englishScore }
        let lower = token.lowercased()
        let extra = lower.contains { Self.extraCodes[$0] != nil }
        guard extra || isNorwegianWord(lower) else { return englishScore }
        var norwegianCodes: [Int] = []
        var upper = false
        for ch in token {
            guard let code = Self.norwegianCode(ch) else { continue }
            norwegianCodes.append(code)
            if ch.isUppercase { upper = true }
        }
        let norwegianScore = norwegianGrams.averageLogProbability(norwegianCodes, hasUpper: upper)
        return extra ? norwegianScore : max(englishScore, norwegianScore)
    }

    /// A word of the Norwegian list, or a Norwegian inflection of one (bilen).
    private func isNorwegianWord(_ lower: String) -> Bool {
        if norwegianLevels[lower] != nil { return true }
        for suffix in Self.norwegianSuffixes where lower.count > suffix.count + 2 && lower.hasSuffix(suffix) {
            if norwegianStems[String(lower.dropLast(suffix.count))] != nil { return true }
        }
        return false
    }

    /// The word's level, also for regular inflections of a listed word (nil: not a word).
    public func level(_ token: String) -> Int? {
        let lower = token.lowercased()
        if lower.contains("'") {
            if lower.hasSuffix("'s"), !Self.contractionPossessives.contains(lower) {
                let stem = String(lower.dropLast(2))
                if stem.count >= 2, !stem.contains("'") {
                    let stemLevel = level(stem)
                    let exactLevel = apostropheLevels[lower]
                    if let s = stemLevel, let e = exactLevel { return min(s, e) }
                    if let s = stemLevel { return s }
                }
            }
            if let level = apostropheLevels[lower] { return level }
        }
        let w = lower.filter { $0 != "'" }
        if let level = levels[w] { return level }
        var matched = false
        // SCOWL lists the inflections of its words, so a guessed one counts only for a stem the
        // list itself ranks above its rarest known level: thru (50, and 35 only as one of
        // `commonWords`) + s is no word, and thrus is 소견.
        func consider(_ stem: String) {
            if let l = (stemLevels ?? levels)[stem], l < Self.knownLevel { matched = true }
        }
        // Stems of 3+ letters: ths isn't the+s, ehs isn't eh+s.
        // Silent-e restoration and consonant undoubling only apply to vowel-initial suffixes
        // (so shaks isn't shake+s, and bare -d doesn't turn them into themd).
        for suffix in ["es", "ed", "ing", "er", "ers", "est"] where w.count > suffix.count + 2 && w.hasSuffix(suffix) {
            let stem = String(w.dropLast(suffix.count))
            consider(stem)
            consider(stem + "e")
            // running → run, stopped → stop
            if let last = stem.last, stem.dropLast().last == last { consider(String(stem.dropLast())) }
        }
        for suffix in ["s", "ly"] where w.count > suffix.count + 2 && w.hasSuffix(suffix) {
            consider(String(w.dropLast(suffix.count)))
        }
        // stories → story, denied → deny, heavier → heavy
        for suffix in ["ies", "ied", "ier", "iest", "iers"] where w.count > suffix.count + 1 && w.hasSuffix(suffix) {
            consider(String(w.dropLast(suffix.count)) + "y")
        }
        // Norwegian inflections of a Norwegian stem: bilen, huset, bilene (en, et, ene). Only of a
        // Norwegian word that isn't English too (`norwegianStems`).
        if norwegian {
            for suffix in Self.norwegianSuffixes where w.count > suffix.count + 2 && w.hasSuffix(suffix) {
                if let l = norwegianStems[String(w.dropLast(suffix.count))], l < Self.knownLevel { matched = true }
            }
        }
        // Unlisted guessed inflections (travelling, maths, thans) stay known English, but at the
        // rarest known level so bogus forms (thans = than+s) yield to a Korean word after Korean.
        return matched ? Self.knownLevel : nil
    }

    /// A word people use (SCOWL level ≤ 50, or one of `commonWords`).
    public func isKnownWord(_ token: String) -> Bool {
        level(token).map { $0 <= Self.knownLevel } ?? false
    }

    /// Whether `token` appears in the full SCOWL list (up to level 60, e.g. `mojo`, `karate`),
    /// used to protect rare English dictionary words from turning into kana outside Japanese text.
    public func isListedWord(_ token: String) -> Bool {
        level(token) != nil
    }

    /// Everyday English (level ≤ 20): kept English even right after Korean or Japanese.
    public func isCommonWord(_ token: String) -> Bool {
        level(token).map { $0 <= Self.commonLevel } ?? false
    }

    /// bilen, huset, bilene (en, et, ene; er is English's too). Not the past tense's te and de:
    /// they are romaji's て and で (kake + te is かけて, not a Norwegian word), and the past forms
    /// people use (kjøpte, levde) are in the list as words of their own.
    static let norwegianSuffixes = ["en", "et", "ene"]

    static let shortWords: Set<String> = Set("""
    a i ad ah am an as at aw ax be by do eh go ha he hi hm if in is it lo ma me mo my no of oh ok on or ow ox pa
    pc so to tv uh um up us we ya ye yo id ex vs ai ui ux os js ts
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Norwegian function words and everyday words of one or two letters (bokmål), the ones
    /// `tools/build_norwegian_words.py` keeps: the list's other short entries are noise.
    static let norwegianShortWords: Set<String> = Set("""
    å og er du de en et ei på om så nå ja da ut vi av ha la se si gå få bo by øl øy ås må to ny ta le ro dø sa
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Core computing/web words SCOWL omits or ranks rare (`git`=55, `api` absent) that have no
    /// Korean or Japanese word collision and deserve `commonLevel` (20) in splits and context.
    static let everydayTechWords: Set<String> = Set("""
    api apis app apps cli css git github html http https json npm pdf pkg sql ssh url urls usb wifi www xml yaml zsh
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    /// Everyday/technical words SCOWL is missing or ranks rare.
    public static let commonWords: [String] = """
    ok okay hi hey yeah yep nope lol omg btw thx thanks pls please email emails app apps api apis url urls
    http https www github git commit push pull merge branch repo json yaml xml html css js ts swift python java
    kotlin rust golang npm yarn pnpm node react vue svelte docker kubernetes ios macos android iphone ipad mac wifi bluetooth usb
    login logout signup username password online offline website blog vlog youtube google slack notion figma
    debug deploy refactor config backend frontend database cache server client async await todo todos ai llm gpt
    claude chatgpt laptop smartphone selfie emoji internet podcast startup dev devs devops ui ux
    cli sdk cpu gpu ram ssd pdf pkg csv sql jwt oauth cors grpc wasm zig bun deno vite linux ubuntu nginx redis
    postgres mysql sqlite aws gcp azure vercel supabase sudo ssh zsh gps aka nasa gdp araso mojo keychain
    wanna gonna gotta kinda sorta outta lemme gimme dunno yeah yup nah ain cuz tho thru hiya kiddo sayin
    goin doin nothin somethin y'all ya yo hey oi aye
    wouldn couldn shouldn didn doesn isn wasn weren hasn haven hadn needn mustn aren mightn
    makeup brooklyn shakespeare einstein techno pesto americano cosmo promo chemo garde
    kanji kana romaji hiragana katakana ramen sushi sensei tofu karaoke origami tsunami
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init)
}
