import ArasoCore
import Foundation

// Usage:
//   araso-cli "dkssudgktpdy rmfjgek hello world"   convert arguments
//   araso-cli -v "..."                              also print per-word scores
//   echo "..." | araso-cli                          convert stdin line by line
//   araso-cli --compose < keys.txt                  print "keys<TAB>hangul" per line
//   araso-cli --decide < keys_prev.tsv              heuristic verdict for "keys<TAB>previous" lines
//   araso-cli --type [--japanese] < keys.txt        "keys<TAB>text" after typing keys + Space into a session
// ARASO_LAYOUT=colemak (or colemakDH): keys are that layout's letters, as settings.json's latinLayout.
// ARASO_KOREAN_LAYOUT=sebeolsikFinal or sebeolsik390: Korean is read as 3-set, as settings.json's koreanLayout.
// ARASO_JAPANESE_LAYOUT=qwerty (or colemak, colemakDH): romaji's own layout, as japaneseLayout.
// ARASO_LATIN_LANGUAGES=english,norwegian (or ARASO_NORWEGIAN=1): Norwegian words count on the Latin
// side, as settings.json's latinLanguages.

var args = Array(CommandLine.arguments.dropFirst())
if let name = ProcessInfo.processInfo.environment["ARASO_LAYOUT"], let layout = LatinLayout(rawValue: name) {
    LatinLayout.active = layout
}
if let list = ProcessInfo.processInfo.environment["ARASO_LATIN_LANGUAGES"] {
    EnglishModel.languages = Set(LatinLanguage.list(from: list.split(separator: ",").map(String.init)))
}
if ProcessInfo.processInfo.environment["ARASO_NORWEGIAN"] == "1" {
    EnglishModel.languages.insert(.norwegian)
}
// ARASO_Z_SYMBOLS=1: the z keys type marks (zl →, z. …), as settings.json's zSymbols.
RomajiComposer.zSymbols = ProcessInfo.processInfo.environment["ARASO_Z_SYMBOLS"] == "1"
if let name = ProcessInfo.processInfo.environment["ARASO_JAPANESE_LAYOUT"], let layout = LatinLayout(rawValue: name) {
    LatinLayout.activeRomaji = layout
}
if let name = ProcessInfo.processInfo.environment["ARASO_KOREAN_LAYOUT"], let layout = KoreanLayout(rawValue: name) {
    KoreanLayout.active = layout
}

switch args.first {
case "--compose":
    while let keys = readLine() {
        print("\(keys)\t\(HangulComposer.compose(keys: keys)?.text ?? keys)")
    }
    exit(0)
case "--convert":
    // kana per line → top candidates (ARASO_ENGINE=apple for macOS's engine, google for Google
    // Japanese Input's, else AzooKey)
    MainActor.assumeIsolated {
        let made = Date()
        let converter: JapaneseConverter? = switch ProcessInfo.processInfo.environment["ARASO_ENGINE"] {
        case "apple": AppleJapaneseConverter(learning: nil)
        case "google": GoogleJapaneseConverter(fallback: nil)
        default: AzooKeyConverter()
        }
        guard let converter else {
            print("no Japanese converter"); exit(1)
        }
        // How long the engine took to start: Google's includes its converter's start when it wasn't running.
        FileHandle.standardError.write(Data(String(format: "ready in %.0fms\n", Date().timeIntervalSince(made) * 1000).utf8))
        while let kana = readLine() {
            let start = Date()
            let candidates = converter.candidates(for: kana)
            let ms = Date().timeIntervalSince(start) * 1000
            print("\(kana) [\(String(format: "%.0f", ms))ms]: " + candidates.prefix(8).map { "\($0.text)(\($0.kanaCount))" }.joined(separator: " "))
        }
    }
    exit(0)
case "--convert-all":
    // kana per line → all whole-reading candidates, tab-separated (conversion eval)
    MainActor.assumeIsolated {
        // Fresh, learning-free memory so evaluation isn't affected by earlier runs.
        let memory = FileManager.default.temporaryDirectory.appendingPathComponent("araso-eval-\(UUID().uuidString)")
        let nBest = ProcessInfo.processInfo.environment["ARASO_NBEST"].flatMap(Int.init) ?? 20
        let weight = args.count > 1 ? Double(args[1]) : 1.0 // optional: --convert-all <rerank weight | none>
        let converter: JapaneseConverter
        if ProcessInfo.processInfo.environment["ARASO_ENGINE"] == "apple" {
            guard let apple = AppleJapaneseConverter(learning: nil) else { print("macOS's engine not available"); exit(1) }
            apple.rerankWeight = weight
            converter = apple
        } else if ProcessInfo.processInfo.environment["ARASO_ENGINE"] == "google" {
            guard let google = GoogleJapaneseConverter(fallback: nil) else { print("Google Japanese Input not available"); exit(1) }
            converter = google
        } else {
            guard let azooKey = AzooKeyConverter(memory: memory, nBest: nBest) else { print("no Japanese dictionary found"); exit(1) }
            azooKey.rerankWeight = weight
            converter = azooKey
        }
        while let kana = readLine() {
            let full = converter.candidates(for: kana).filter { $0.kanaCount == kana.count && !$0.isPrediction }
            print(full.map(\.text).joined(separator: "\t"))
        }
    }
    exit(0)
case "--kana":
    // romaji per line → "hiragana<TAB>stray letters"
    while let romaji = readLine() {
        let r = RomajiComposer.compose(romaji)
        print("\(r.text)\t\(r.strayLetters)")
    }
    exit(0)
case "--split":
    // keys per line → "keys<TAB>split text or -<TAB>lead<TAB>detail": `ParticleSplitter.scored`, for tuning
    // the English + particle and English + Korean word splits (--japanese: Japanese particles too).
    let withJapanese = args.count > 1 && args[1] == "--japanese"
    let splitter = ParticleSplitter(english: .shared, japanese: withJapanese ? JapaneseModel.shared : nil)
    while let keys = readLine() {
        if let scored = splitter.scored(keys, japaneseOn: withJapanese) {
            print("\(keys)\t\(scored.split.text)\t\(String(format: "%+.2f", scored.lead))\t\(scored.detail)")
        } else {
            print("\(keys)\t-\t\t")
        }
    }
    exit(0)
case "--decide":
    // Optional: --decide --japanese [offset]. ARASO_KOREAN=0: with Korean off.
    let withJapanese = args.count > 1 && args[1] == "--japanese"
    // Experiments: ARASO_KO_SOURCE=tiers|corpus|max, ARASO_KO_OFFSET=<double>
    let env = ProcessInfo.processInfo.environment
    let withKorean = env["ARASO_KOREAN"] != "0"
    let korean = env["ARASO_KO_SOURCE"].flatMap(KoreanModel.Source.init(rawValue:)).map(KoreanModel.init(source:)) ?? .shared
    let heuristic = HeuristicEngine(korean: korean,
                                    japanese: withJapanese ? JapaneseModel.shared : nil)
    if let offset = env["ARASO_KO_OFFSET"].flatMap(Double.init) { heuristic.koreanOffset = offset }
    if let bias = env["ARASO_JA_CONTEXT"].flatMap(Double.init) { heuristic.japaneseContextBias = bias }
    if let bias = env["ARASO_CONTEXT"].flatMap(Double.init) { heuristic.contextBias = bias }
    if let factor = env["ARASO_SWITCH"].flatMap(Double.init) { heuristic.switchBiasFactor = factor }
    if let penalty = env["ARASO_RARE"].flatMap(Double.init) { heuristic.rareWordFloorPenalty = penalty }
    if let floors = env["ARASO_KO_FLOOR"]?.split(separator: ",").compactMap({ Double($0) }), floors.count == 2 {
        heuristic.koreanKnownFloor = (floors[0], floors[1])
    }
    if withJapanese, args.count > 2, let offset = Double(args[2]) { heuristic.japaneseOffset = offset }
    let engine = SplittingEngine(base: heuristic, english: heuristic.english, japanese: heuristic.segmenter)
    // ARASO_TIMING=1: also time the preview decision (every keystroke) and the final one
    // (once, at Space/Return) per line.
    let timing = env["ARASO_TIMING"] != nil
    var times: [Double] = [], finals: [Double] = []
    while let line = readLine() {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let previous = fields.count > 1 ? Language(rawValue: fields[1]) : nil
        let earlier = fields.count > 2 ? Language(rawValue: fields[2]) : nil
        var start = DispatchTime.now().uptimeNanoseconds
        if timing {
            _ = engine.decide(fields[0], context: DecisionContext(previousLanguage: previous, earlierLanguage: earlier, partial: true, korean: withKorean))
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            start = DispatchTime.now().uptimeNanoseconds
        }
        let d = engine.decide(fields[0], context: DecisionContext(previousLanguage: previous, earlierLanguage: earlier, korean: withKorean))
        if timing { finals.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6) }
        print("\(fields[0])\t\(d.language.rawValue)\t\(String(format: "%.4f", d.confidence))\t\(d.output)\t\(d.explanation)\t\(d.runnerUp?.rawValue ?? "")"
              + (timing ? String(format: "\t%.2fms\t%.2fms", times.last!, finals.last!) : ""))
    }
    if timing, times.count > 1 {
        times.removeFirst() // the first line also loads the models
        finals.removeFirst()
        FileHandle.standardError.write(String(format: "keystroke avg %.2f max %.2f ms; final avg %.2f max %.2f ms\n",
                                              times.reduce(0, +) / Double(times.count), times.max()!,
                                              finals.reduce(0, +) / Double(finals.count), finals.max()!).data(using: .utf8)!)
    }
    exit(0)
case "--type":
    // Each line's keys and a Space through a fresh InputSession (real engines, no converter):
    // what ends up in the field, as typed. ARASO_THRESHOLD=0.97: as in a Strict app.
    // ARASO_CAPS_LOCK=1: typed with Caps Lock on (the keys as Shift alone types them), and the
    // keys passed on go in in capitals, as macOS types them. ARASO_FIX_SLIPS=1: with `fixSlips` on.
    // ARASO_KOREAN=0: with Korean off. `text<TAB>keys`: typed right after that text, as after a click there.
    let withJapanese = args.count > 1 && args[1] == "--japanese"
    let capsLock = ProcessInfo.processInfo.environment["ARASO_CAPS_LOCK"] == "1"
    let withKorean = ProcessInfo.processInfo.environment["ARASO_KOREAN"] != "0"
    let fixSlips = ProcessInfo.processInfo.environment["ARASO_FIX_SLIPS"] == "1"
    let heuristic = HeuristicEngine(japanese: withJapanese ? JapaneseModel.shared : nil)
    let threshold = ProcessInfo.processInfo.environment["ARASO_THRESHOLD"].flatMap(Double.init)
    let policies = AppPolicies(overrides: threshold.map { ["*": AppPolicy.Override(conversionThreshold: $0)] } ?? [:])
    MainActor.assumeIsolated {
        let engine = DictionaryEngine(base: SplittingEngine(base: heuristic, english: heuristic.english, japanese: heuristic.segmenter),
                                    storeURL: FileManager.default.temporaryDirectory.appendingPathComponent("araso-type-\(UUID().uuidString).json"))
        while let line = readLine() {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            let keys = String(parts[parts.count - 1])
            let field = PlainTextField()
            if parts.count == 2 {
                field.text = String(parts[0])
                field.cursor = (field.text as NSString).length
            }
            let session = InputSession(engine: engine, policies: policies, japaneseEnabled: withJapanese, fixSlips: fixSlips, koreanEnabled: withKorean)
            for ch in keys + " " {
                let handled = session.handle(ch.isLetter ? .letter(ch) : .printable(ch), client: field, capsLock: capsLock)
                if !handled { field.insertText(capsLock ? String(ch).uppercased() : String(ch), replacing: nil) } // the app types keys passed on
            }
            print("\(line)\t\(field.text)")
        }
    }
    exit(0)
default:
    break
}

let verbose = args.first == "-v"
if verbose { args.removeFirst() }

let heuristic = HeuristicEngine()
let converter = TextConverter(engine: SplittingEngine(base: heuristic, english: heuristic.english, japanese: heuristic.segmenter))

func run(_ line: String) {
    let result = converter.convert(line)
    print(result.output)
    guard verbose else { return }
    for word in result.words {
        let d = word.decision
        let lang = ["english": "en", "korean": "ko", "mixed": "mixed", "japanese": "ja"][d.language.rawValue] ?? d.language.rawValue
        print(String(format: "  %-16@ → %@ [%@ %.2f] %@", word.keys as NSString, d.output, lang, d.confidence, d.explanation))
    }
}

if args.isEmpty {
    while let line = readLine() { run(line) }
} else {
    run(args.joined(separator: " "))
}

/// A text field for `--type`: committed text, an optional marked span, and a caret.
final class PlainTextField: TextClient {
    var text = ""
    var marked = NSRange(location: NSNotFound, length: 0)
    var cursor = 0

    func setMarkedText(_ s: String) {
        setMarkedText(s, replacing: NSRange(location: cursor, length: 0))
    }

    func setMarkedText(_ s: String, replacing range: NSRange) {
        let target = marked.location != NSNotFound ? NSUnionRange(range, marked) : range
        text = (text as NSString).replacingCharacters(in: target, with: s)
        let length = (s as NSString).length
        marked = length > 0 ? NSRange(location: target.location, length: length) : NSRange(location: NSNotFound, length: 0)
        cursor = target.location + length
    }

    func insertText(_ s: String, replacing range: NSRange?) {
        let target = range ?? (marked.location != NSNotFound ? marked : NSRange(location: cursor, length: 0))
        text = (text as NSString).replacingCharacters(in: target, with: s)
        marked = NSRange(location: NSNotFound, length: 0)
        cursor = target.location + (s as NSString).length
    }

    func selectedRange() -> NSRange { NSRange(location: cursor, length: 0) }
    func markedRange() -> NSRange { marked }
    func text(in range: NSRange) -> String? {
        NSMaxRange(range) <= (text as NSString).length ? (text as NSString).substring(with: range) : nil
    }
}
