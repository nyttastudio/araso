import Foundation

/// Character 4-gram language model (Witten-Bell interpolated down to bigrams) plus a word list
/// with how common each word is, from SCOWL (Data/english_words.txt: word<TAB>level, 10 = most common … 60).
public final class EnglishModel: @unchecked Sendable {
    // Symbols: 0 = word boundary, 1...26 = a...z
    private static let symbols = 27
    private let fourgrams: [Float]
    private let fourContexts: [Float]
    private let trigrams: [Float]
    private let triContexts: [Float]
    private let bigrams: [Float]
    private let biContexts: [Float]
    /// SCOWL level of each word (lowercase, letters only).
    private let levels: [String: Int]
    /// SCOWL level of apostrophized forms (`don't`, `clem's`), matched when typed with `'`.
    private let apostropheLevels: [String: Int]
    /// The levels a guessed inflection may take from its stem: the list's own, not `commonWords`
    /// (nil: `levels`).
    private let stemLevels: [String: Int]?
    private let smoothing: Float = 0.5
    private let backoffWeight: Float = 15.0

    /// Words up to this level count as English words (a score floor, protection from kana).
    public static let knownLevel = 50
    /// Words up to this level are everyday English (you, sense, machine, for, got).
    public static let commonLevel = 20
    /// Level given to `commonWords` (tech terms and slang SCOWL lacks): known, not "common".
    static let extraLevel = 35
    /// Letter n-grams come from this list when it's there (macOS ships it): its 235k words
    /// separate English spelling from Korean keys better than SCOWL's 125k (measured).
    public static let spellingListPath = "/usr/share/dict/words"

    /// macOS's list, else the same list shipped with Araso (Data/english_spelling.txt, web2, which
    /// Windows doesn't have): without it English scores differently and Japanese loses words.
    public static var spellingList: String? {
        FileManager.default.fileExists(atPath: spellingListPath) ? spellingListPath : Resources.englishSpelling?.path
    }

    /// Loading the word list takes a moment; share one instance.
    public static let shared = EnglishModel(listURL: Resources.englishWords, spellingPath: spellingList)

    /// Acronyms people write (RNA, GMT, WYSIWYG; SCOWL, Data/english_acronyms.txt), in capitals.
    public static let acronyms: Set<String> = {
        guard let url = Resources.englishAcronyms, let text = try? String(contentsOf: url, encoding: .utf8) else {
            NSLog("Araso: English acronym list missing")
            return []
        }
        return Set(text.split(whereSeparator: \.isNewline).map(String.init))
    }()

    /// From a word<TAB>level file; a missing file leaves only `commonWords` (logged). N-grams
    /// are trained on `spellingPath`'s words when it can be read, otherwise on the list.
    public convenience init(listURL: URL?, spellingPath: String? = nil, extraWords: [String] = EnglishModel.commonWords) {
        var levels: [String: Int] = [:]
        if let listURL, let text = try? String(contentsOf: listURL, encoding: .utf8) {
            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(separator: "\t")
                if parts.count == 2, let level = Int(parts[1]) { levels[String(parts[0])] = level }
            }
        }
        if levels.isEmpty { NSLog("Araso: English word list missing (%@)", listURL?.path ?? "nil") }
        let listed = levels
        for word in extraWords {
            let w = word.lowercased()
            let target = Self.everydayTechWords.contains(w) ? Self.commonLevel : Self.extraLevel
            levels[w] = min(levels[w] ?? target, target)
        }
        let spelling = spellingPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .split(whereSeparator: \.isNewline).map { $0.lowercased() }
        self.init(levels: levels, spelling: spelling.map { $0 + extraWords }, stems: listed)
    }

    /// For tests: these words at a middle level.
    public convenience init(words list: [String]) {
        self.init(levels: Dictionary(list.map { ($0.lowercased(), Self.extraLevel) }, uniquingKeysWith: min))
    }

    private static let contractionPossessives: Set<String> = [
        "it's", "let's", "that's", "what's", "who's", "where's", "there's", "here's", "how's", "he's", "she's", "one's",
    ]

    public init(levels raw: [String: Int], spelling: [String]? = nil, stems: [String: Int]? = nil) {
        let n = Self.symbols
        var four = [Float](repeating: 0, count: n * n * n * n)
        var fourCtx = [Float](repeating: 0, count: n * n * n)
        var tri = [Float](repeating: 0, count: n * n * n)
        var triCtx = [Float](repeating: 0, count: n * n)
        var bi = [Float](repeating: 0, count: n * n)
        var biCtx = [Float](repeating: 0, count: n)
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
                    if stripped.count > 2 || Self.shortWords.contains(stripped) {
                        levels[stripped] = min(levels[stripped] ?? unpunctuatedLevel, unpunctuatedLevel)
                    }
                } else {
                    guard !lower.isEmpty, lower.allSatisfy({ $0.isASCII && $0.isLetter }) else { continue }
                    // Many 1–2 letter list entries aren't words people type ("ra", "ko"); only real ones count.
                    if lower.count > 2 || Self.shortWords.contains(lower) {
                        levels[lower] = min(levels[lower] ?? level, level)
                    }
                }
            }
            return (levels, apostrophe)
        }
        let norm = normalized(raw)
        stemLevels = stems.map { normalized($0).plain }
        for word in spelling ?? Array(norm.plain.keys) {
            let scalars = word.unicodeScalars
            guard !scalars.isEmpty,
                  scalars.allSatisfy({ (65...90).contains($0.value) || (97...122).contains($0.value) }) else { continue }
            var a = 0, b = 0, c = 0
            for scalar in scalars {
                let v = Int(scalar.value)
                let d = v >= 97 ? v - 96 : v - 64
                bi[c * n + d] += 1
                biCtx[c] += 1
                let bc = b * n + c
                tri[bc * n + d] += 1
                triCtx[bc] += 1
                let abc = a * n * n + bc
                four[abc * n + d] += 1
                fourCtx[abc] += 1
                (a, b, c) = (b, c, d)
            }
            bi[c * n] += 1
            biCtx[c] += 1
            let bc = b * n + c
            tri[bc * n] += 1
            triCtx[bc] += 1
            let abc = a * n * n + bc
            four[abc * n] += 1
            fourCtx[abc] += 1
        }
        fourgrams = four
        fourContexts = fourCtx
        trigrams = tri
        triContexts = triCtx
        bigrams = bi
        biContexts = biCtx
        self.levels = norm.plain
        self.apostropheLevels = norm.apostrophe
    }

    public var wordCount: Int { levels.count }

    /// Average natural-log probability per symbol (letters + end marker): Laplace-smoothed
    /// character 3-grams (preserving exact scale across short keys, identifiers, and slip checks),
    /// refined on 5+ letter lowercase tokens by a bounded character 4-gram adjustment.
    /// Real English words land around -1.8…-2.4; keyboard mash around -3.5 or lower.
    public func averageLogProbability(_ token: String) -> Double {
        let n = Self.symbols
        var a = 0, b = 0, c = 0, letters = 0
        var hasUpper = false
        var total3: Double = 0
        var total4: Double = 0
        @inline(__always) func step(_ d: Int) {
            let bc = b * n + c
            let p3 = (trigrams[bc * n + d] + smoothing) / (triContexts[bc] + smoothing * Float(n))
            total3 += log(Double(p3))
            let abc = a * n * n + bc
            let p4 = (fourgrams[abc * n + d] + smoothing) / (fourContexts[abc] + smoothing * Float(n))
            total4 += log(Double(p4))
            (a, b, c) = (b, c, d)
        }
        for scalar in token.unicodeScalars {
            let v = Int(scalar.value)
            if v >= 97 && v <= 122 {
                letters += 1
                step(v - 96)
            } else if v >= 65 && v <= 90 {
                hasUpper = true
                letters += 1
                step(v - 64)
            }
        }
        guard letters > 1 else { return -10 }
        step(0)
        let avg3 = total3 / Double(letters + 1)
        guard letters >= 5, !hasUpper else { return avg3 }
        let avg4 = total4 / Double(letters + 1)
        let delta = max(-0.25, min(0.25, 0.35 * (avg4 - avg3)))
        return avg3 + delta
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

    static let shortWords: Set<String> = Set("""
    a i ad ah am an as at aw ax be by do eh go ha he hi hm if in is it lo ma me mo my no of oh ok on or ow ox pa
    pc so to tv uh um up us we ya ye yo id ex vs ai ui ux os js ts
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
