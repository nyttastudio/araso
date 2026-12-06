import Foundation
import Testing
@testable import ArasoCore

let splitting = SplittingEngine(base: sharedEngine, english: sharedEngine.english)

@Suite struct MixedWordTests {
    @Test(arguments: [
        ("githubdp", "github에"), ("APIfmf", "API를"), ("commitgotj", "commit해서"),
        ("serverdptj", "server에서"), ("pythondmfh", "python으로"), ("deploygoTdj", "deploy했어"),
        // Names typed with their capitals, in the word list or not.
        ("TextEditdptj", "TextEdit에서"), ("Slackdptj", "Slack에서"), ("VSCodedptj", "VSCode에서"),
        ("GitHubdp", "GitHub에"), ("iPhonedptj", "iPhone에서"),
        // Acronyms starting on a Korean shift key, typed in capitals throughout.
        ("TVdp", "TV에"), ("QAfmf", "QA를"), ("RNdms", "RN은"),
    ])
    func splitsEnglishPlusParticle(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed, "\(d.explanation)")
        #expect(d.output == expected)
    }

    /// A name the word list doesn't know, written with its capital (Araso, Legato, Esc), splits
    /// before a core particle (no `unknownFront` there), and the English + Korean word cut it has to
    /// clear is scored at the cost it would pay standing: Lega + 새를 doesn't bar Legato + 를.
    @Test(arguments: [("Arasork", "Araso가"), ("Arasodp", "Araso에"), ("Legatofmf", "Legato를"), ("Legatodptj", "Legato에서"),
                      ("Escrk", "Esc가"), ("Escfmf", "Esc를"), ("Raycastdptj", "Raycast에서")])
    func splitsNamePlusCoreParticle(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed && d.output == expected, "\(keys) → \(d.output) \(d.explanation)")
    }

    // An acronym that a lingering Shift could also read as Korean (TM as 쓰, TL as 씨) splits when the
    // particle is the form its last letter's name takes (티엠은, 이엘이), or when the Korean reading
    // puts the wrong form after its word (씨을, 꺼을: no word + particle floor).
    @Test(arguments: [("TMdms", "TM은"), ("TMdmf", "TM을"), ("TLdms", "TL은"), ("TLdmf", "TL을"),
                      ("ELdl", "EL이"), ("ELdms", "EL은"), ("RJdmf", "RJ을"), ("RJdl", "RJ이")])
    func acronymWithAgreeingParticleSplits(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // The same shape stays Korean when the Korean reading is right too: 는 after 티엠 is the wrong
    // form (TM은), and 에 has one form for both (씨에, TL에). Typed without the lingering Shift
    // (Tkfdmf, Tlsms) it's plain Korean.
    @Test(arguments: [("TMsms", "쓰는"), ("RNsms", "꾸는"), ("TLdp", "씨에"), ("Tkfdmf", "쌀을"), ("Tlsms", "씨는")])
    func acronymShapedParticleKoreanStaysKorean(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    @Test func particleFormFollowsTheFinalSound() {
        typealias M = MixedWord
        #expect(M.particleAgrees("을", final: M.finalSound(of: "책")!) == true)
        #expect(M.particleAgrees("를", final: M.finalSound(of: "책")!) == false)
        #expect(M.particleAgrees("이", final: M.finalSound(of: "씨")!) == false)
        #expect(M.particleAgrees("가", final: M.finalSound(of: "씨")!) == true)
        #expect(M.particleAgrees("로", final: M.finalSound(of: "울")!) == true) // 서울로
        #expect(M.particleAgrees("으로", final: M.finalSound(of: "울")!) == false)
        #expect(M.particleAgrees("을", final: M.finalSound(of: "울")!) == true)
        #expect(M.particleAgrees("에", final: M.finalSound(of: "씨")!) == nil)
        #expect(M.particleAgrees("은", final: M.finalSound(ofAcronym: "TM")) == true)
        #expect(M.particleAgrees("는", final: M.finalSound(ofAcronym: "TM")) == false)
        #expect(M.particleAgrees("는", final: M.finalSound(ofAcronym: "TV")) == true)
        #expect(M.particleAgrees("로", final: M.finalSound(ofAcronym: "URL")) == true)
    }

    // A lingering Shift (ㄲ then ㅜ as N) doesn't make the front a name: no split.
    @Test(arguments: [("RNfdmf", "꿀을"), ("qkRNleh", "바뀌도"), ("djEJsrj", "어떤거"), ("TMfkrh", "쓰라고")])
    func lingeringShiftIsNotAName(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // Shift held on from ㄲ through two syllables (깔끔 of 깔끔하다 as RKFRMA) isn't an acronym
    // before 하다, nor a name when it starts mid-word (것뿐 as rjtQNS): no split.
    @Test(arguments: [("RKFRMAgkek", "깔끔하다"), ("RKFRMAgo", "깔끔해"), ("RKFRMAgks", "깔끔한"),
                      ("TMFTMFgkek", "쓸쓸하다"), ("rjtQNSdldpdy", "것뿐이에요"), ("dkwjTLGKSxp", "아저씨한테")])
    func heldShiftIsNotAnAcronym(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // One syllable held is still an acronym (RNA, not 꿈), and so are capitals whose syllables
    // nobody writes (TOEIC, not 썌땿).
    @Test(arguments: [("RNAfmf", "RNA를"), ("RNArk", "RNA가"), ("TOEICdms", "TOEIC은")])
    func acronymsShapedLikeHeldShiftSplit(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // An acronym people write (RNA, WYSIWYG) before a particle, in keys Shift held on would also
    // make Korean (꿈까지), stays an acronym when the particle is the form it takes (RNA를, not
    // RNA을: that is 꿈을). Keys spelling no acronym (EKF, RMX) are still held Shift (딸한테).
    @Test(arguments: [("RNARkwl", "RNA까지"), ("RNAaks", "RNA만"), ("RNAsms", "RNA는"), ("RNAfmf", "RNA를"),
                      ("WYSIWYGfmf", "WYSIWYG를"), ("WYSIWYGdl", "WYSIWYG이"), ("WYSIWYGeh", "WYSIWYG도")])
    func acronymBeforeParticleOverHeldShift(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    /// Developer acronyms SCOWL lacks, so not in `EnglishModel.acronyms`: keys from outside the
    /// list the held-Shift guard was built and measured on.
    static let techAcronyms = """
    ACL AGI AKS ALB APT ARM ASR AWS BDD BOM CDN CI CICD CLI CLR COO CORS CRLF CRM CRUD CSP CSR CSRF CSS
    CSV CTO DB DDD DDL DDOS DL DML DNS DOM DPI ECR ECS EKS ELB ELT EOF EOL ERP ETL FPS GAN GCP GIL GKE
    GPT GRPC HDR HTTPS IAM IDS IOPS IOT IPS JDK JPG JRE JSON JVM JWT KPI KVM LLM LLVM LSTM LTE LTS MIME
    ML MR MTTR MVC MVVM NAT NLB NLP NPM NPU OKR OLAP OLED OLTP OOP ORM OTP PIP PKI PL PNG POC PWA QPS
    RAG RBAC RDB RDBMS RDS REPL REST RFID RHEL RLHF RNN ROI RPC RPO RPS RTO SCM SDK SEO SFT SFTP SLA SLI
    SLO SNS SOAP SPA SQS SSD SSG SSH SSL SSO STT SVG TCP TLS TPS TPU TSV TTS UDP UEFI UI URI UTF UX VM
    VPC VPN WAF WAN WASM WSL WWDC XSS YAML YUM
    """.split(whereSeparator: \.isWhitespace).map(String.init)

    // Those acronyms before particles, on every layout: where held Shift could make them Korean,
    // the particle splitter still splits them as acronym + particle, though the list doesn't name them (their
    // keys spell Hangul nobody writes, or one syllable before a particle: RAG를, ETL에).
    @Test(arguments: LatinLayout.allCases)
    func techAcronymsBeforeParticlesOverHeldShift(layout: LatinLayout) {
        LatinLayout.$override.withValue(layout) {
            var held = 0
            for acronym in Self.techAcronyms {
                for (particle, hangul) in [("fmf", "를"), ("dp", "에"), ("aks", "만"), ("Rkwl", "까지"), ("dptj", "에서"),
                                           ("fh", "로"), ("eh", "도"), ("dml", "의")] {
                    let keys = acronym + String(particle.map(layout.character(onSeat:)))
                    guard keys.allSatisfy(\.isLetter), DubeolsikLayout.hasHeldOverCapital(keys) else { continue }
                    held += 1
                    let d = splitting.decide(keys, context: DecisionContext())
                    #expect(d.language == .mixed && d.output == acronym + hangul, "\(layout) \(keys) → \(d.output) \(d.explanation)")
                }
            }
            #expect(held > 0, "no key reached held Shift on \(layout)")
        }
    }

    @Test(arguments: [("RNAdmf", "꿈을"), ("RNAdms", "꿈은"), ("EKFgksxp", "딸한테"), ("RMXdldi", "끝이야"),
                      ("QNSdldi", "뿐이야"), ("EKDdmf", "땅을"), ("EHSms", "또는"), ("TMdl", "쓰이")])
    func heldShiftWithoutAnAcronymStaysKorean(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // On Colemak other acronyms sit on the Korean shift keys' seats (G on T's: ㅆ): GMT까지, GED는,
    // but GED + 은 (쌓은) is the form GED doesn't take.
    @Test(arguments: [("GMTPewi", "GMT까지", Language.mixed), ("GEDrmr", "GED는", .mixed), ("GEDsmr", "쌓은", .korean)])
    func acronymBeforeParticleOverHeldShiftOnColemak(keys: String, expected: String, language: Language) {
        LatinLayout.$override.withValue(.colemak) {
            let d = splitting.decide(keys, context: DecisionContext())
            #expect(d.language == language, "\(keys) → \(d.output) \(d.explanation)")
            #expect(d.output == expected)
        }
    }

    // Fast-typed Korean whose first two keys spell an acronym stays Korean: it reads as Korean
    // throughout (따라서 as EKfktj); its first syllable is rare but has been seen (삐졌어 as QLwuTdj,
    // 쭈그리고 as WNrmflrh, from the word lists); or no known Korean word follows (뾰족한 as QYwhrgks).
    // The word after may hold a rare syllable (또공룡이 as EHrhdfyddl): only the front is judged.
    // 쓰정책 and 씨서버 are what TMwjdcor and TLtjqj give: the acronym + Korean word shape that can't
    // be told from Korean.
    @Test(arguments: [("EKfktj", "따라서"), ("RJsoek", "꺼내다"), ("WHroek", "쪼개다"), ("TMfprl", "쓰레기"),
                      ("RUdksrh", "껴안고"), ("ELehdrkq", "띠동갑"), ("QYwhrgks", "뾰족한"), ("QLdpfh", "삐에로"),
                      ("QLwuTdj", "삐졌어"), ("WUajrek", "쪄먹다"), ("WUqjfuTdj", "쪄버렸어"), ("WlffjTdj", "찔렀어"),
                      ("WNrmflrh", "쭈그리고"), ("EHrhdfyddl", "또공룡이"),
                      ("TMwjdcor", "쓰정책"), ("TLtjqj", "씨서버")])
    func acronymShapedKoreanStaysKorean(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .korean, "\(keys) → \(d.output) \(d.explanation)")
        #expect(d.output == expected)
    }

    // A whole Korean word straight after an English one, no space.
    @Test(arguments: [
        ("hellodnjfem", "hello월드"), ("githubtjqj", "github서버"), ("loginghkaus", "login화면"),
        ("designvhsxm", "design폰트"), ("Reactzjavhsjsxm", "React컴포넌트"), ("VSCodetjfwjd", "VSCode설정"),
        // An acronym or name starting on a Korean shift key (P, W, O) is still English: the Korean
        // word's lowercase after it is no lingering Shift.
        ("PDFvkdlf", "PDF파일"), ("WWDCvhfja", "WWDC포럼"), ("OAuthdlswmd", "OAuth인증"),
        // ㅒ/ㅖ after a capital (RPA, TPS): the key before was typed with Shift too, so not a syllable.
        ("RPAdlswmd", "RPA인증"), ("TPSvkdlf", "TPS파일"),
        // An acronym whose capitals a lingering Shift could explain (EU as ㄸ+ㅕ) still splits when
        // the whole token doesn't read as Korean (뗘, 쎠, 쓔 are syllables nobody types) and a known
        // Korean word follows.
        ("EUwjdcor", "EU정책"), ("TUtjqj", "TU서버"), ("TBvkdlf", "TB파일"), ("ETLwjdcor", "ETL정책"), ("TTLtjfwjd", "TTL설정"),
        // A word with a particle after it, even one the lists don't have: PC + 카톡에서, not
        // PCzkxhr (a "name" for its capital C) + 에서, nor PCzk + 톡에서.
        ("PCzkxhrdptj", "PC카톡에서"), ("APIzkxhrdptj", "API카톡에서"),
    ])
    func splitsEnglishPlusKoreanWord(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed, "\(d.explanation)")
        #expect(d.output == expected)
    }

    // Korean typed with shift (쌍꺼풀은, 있어, 끝에서, 쐈어요) isn't a capitalized name;
    // names that spell like English (cartman ≠ car스무) and clean romaji (はさんそを) stay whole.
    @Test(arguments: ["work", "park", "hello", "thanks", "dkssudgktpdy", "akadp", "ruxdp", "wkfrk",
                      "TkdRjvnfdms", "dlTdj", "Rmxdptj", "ThkTdjdy", "RoRmtgkgfusk",
                      "cartman", "Cartman", "stuntman", "comstock", "wolfsbane", "hasansowo", "nonakawo",
                      // Names ending in the keys of 도, 나, 이, 해 (eh, sk, di, go) stay whole: the name
                      // allowance covers core particles only.
                      "Neleh", "Kursk", "Jordi", "Thiago", "Hidalgo", "Rinaldi",
                      // Real words/names must not split on 2-letter acronyms or `면` (aus).
                      "kraus", "mork", "sark", "lago", "Bork", "qcordms"])
    func leavesWholeWordsAlone(keys: String) {
        #expect(splitting.decide(keys, context: DecisionContext()).language != .mixed)
    }

    /// Lowercase consonant-only tech abbreviations (ms, ssh, zsh, kb, px), 2-letter TitleCase
    /// names (Qt, Go), and the `면`/`이면` conditional ending split cleanly.
    @Test(arguments: [
        ("ASCIIaus", "ASCII면"), ("PRdlaus", "PR이면"), ("JSONdlaus", "JSON이면"), ("Gitdlaus", "Git이면"),
        ("msdlqslek", "ms입니다"), ("msdlrh", "ms이고"), ("sshfh", "ssh로"), ("zshdml", "zsh의"),
        ("kbfh", "kb로"), ("pxfh", "px로"), ("Qtrk", "Qt가"),
    ])
    func splitsTechAbbreviationsAndConditionalEnding(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext())
        #expect(d.language == .mixed && d.output == expected, "\(keys) → \(d.output) \(d.explanation)")
    }

    /// After Korean, unknown TitleCase names also split before `도` and `나` (`Raycast나`, `Esc도`),
    /// while standalone `Kursk` and `Neleh` still stay English.
    @Test(arguments: [("Raycastsk", "Raycast나"), ("Esceh", "Esc도"), ("Arasoeh", "Araso도"), ("Arasosk", "Araso나")])
    func splitsNamePlusDoNaAfterKorean(keys: String, expected: String) {
        let d = splitting.decide(keys, context: DecisionContext(previousLanguage: .korean))
        #expect(d.language == .mixed && d.output == expected, "\(keys) → \(d.output) \(d.explanation)")
    }

    /// One foreign word embedded in a sentence (`[A, A, B]` with `A != B`) doesn't hijack the
    /// sentence's context for the following word (`머지하지 말고 rebase 해 주세요`, `I love 한글 so`),
    /// while two consecutive words of `B` switch the sentence to `B`.
    @Test func multiWordContextWindowPreservesSentenceAcrossSingleForeignWord() {
        let converter = TextConverter(engine: splitting)
        #expect(converter.convert("ajwlgkwl akfrh rebase go wntpdy").output == "머지하지 말고 rebase 해 주세요")
        #expect(converter.convert("ajwlgkwl akfrh rebase feature to main").output == "머지하지 말고 rebase feature to main")
        #expect(converter.convert("I love gksrmf so much").output == "I love 한글 so much")

        // Japanese sentence with a single embedded English word keeps Japanese context for `sore`.
        let triSplitting = SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter)
        let afterEmbedded = triSplitting.decide("sore", context: DecisionContext(previousLanguage: .english, earlierLanguage: .japanese))
        #expect(afterEmbedded.language == .japanese && afterEmbedded.output == "それ", "\(afterEmbedded.output) \(afterEmbedded.explanation)")
        // Core SCOWL 10 English (`you`) still stays English there.
        let coreEn = triSplitting.decide("you", context: DecisionContext(previousLanguage: .english, earlierLanguage: .japanese))
        #expect(coreEn.language == .english, "\(coreEn.output) \(coreEn.explanation)")
    }

    @Test func escCyclesThroughReadings() {
        #expect(Language.english.next(for: "githubdp") == .mixed)
        #expect(Language.mixed.next(for: "githubdp") == .english) // 햐소ㅕㅠ에 is garbled: skipped
        #expect(Language.korean.next(for: "githubdp") == .english)
        #expect(Language.english.next(for: "dkssud") == .korean)
        // No split available: english ↔ korean.
        #expect(Language.english.next(for: "hello") == .korean)
        // The engine's split (x에), which the particle split doesn't find: ㅌ에 is garbled, skipped.
        #expect(Language.english.next(for: "xdp", splits: true) == .mixed)
        #expect(Language.mixed.next(for: "xdp", splits: true) == .english)
        // Chat jamo (ㅜㅜ, ㅋㅋ) are a clean Korean reading, not garbled.
        #expect(Language.english.next(for: "nn", japanese: true) == .korean)
        #expect(Language.korean.next(for: "nn", japanese: true) == .japanese)
        #expect(Language.japanese.next(for: "nn", japanese: true) == .english)
    }

    /// Every two of ㄱ…ㅎ typed alone (ㅁㅊ, ㅈㅅ, ㄹㅇ) is a reading the switch key reaches, also
    /// when the keys read cleanly as romaji and English both (ra: ら, ra, ㄱㅁ).
    @Test(arguments: [true, false])
    func switchKeyReachesEveryConsonantPair(japanese: Bool) {
        let keys = Array("rsefaqtdwczxvg")
        for a in keys { for b in keys {
            let pair = String([a, b])
            var language = Language.english, seen: [Language] = []
            for _ in 0..<4 { language = language.next(for: pair, japanese: japanese); seen.append(language) }
            #expect(seen.contains(.korean), "\(pair): \(seen)")
        }}
    }

    @Test func mixedSentence() {
        let converter = TextConverter(engine: splitting)
        #expect(converter.convert("dlrjs githubdp commitgkf rjdi").output == "이건 github에 commit할 거야")
    }

    @Test(arguments: [
        ("gitsms", Language.mixed, "git는"), ("ayesms", .mixed, "aye는"), ("rebeccark", .mixed, "rebecca가"),
        ("pkgfh", .mixed, "pkg로"), ("Qtrk", .mixed, "Qt가"), ("Notionkara", .japanese, "Notionから"),
        ("kitchenkara", .japanese, "kitchenから"), ("tokende", .japanese, "tokenで"), ("wonkara", .japanese, "wonから"),
    ])
    func splitsImprovedEnglishAndParticles(keys: String, language: Language, expected: String) {
        let triSplitting = SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter)
        let d = triSplitting.decide(keys, context: DecisionContext())
        #expect(d.language == language && d.output == expected, "\(keys) → \(d.language) \(d.output) \(d.explanation)")
    }

    @Test(arguments: ["chandi", "mardi", "sandi", "Mardi", "Sandi", "Berk", "Gork", "Chemo"])
    func namesEndingInDiAndShortStemsStayWholeEnglish(keys: String) {
        let triSplitting = SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter)
        let d = triSplitting.decide(keys, context: DecisionContext())
        #expect(d.language == .english, "\(keys) → \(d.output) \(d.explanation)")
    }
}

@Suite struct AppPolicyTests {
    /// No app is special unless the user lists it.
    @Test func everyAppStartsAtTheDefault() {
        let policies = AppPolicies()
        #expect(policies.policy(for: "com.apple.Terminal") == .standard)
        #expect(policies.policy(for: "com.kakao.KakaoTalkMac") == .standard)
        #expect(policies.policy(for: nil) == .standard)
        #expect(policies.apps.isEmpty)
    }

    @Test func userEntriesAndPrefixes() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-apps-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"com.apple.Terminal": {"enabled": false}, "com.jetbrains.": {"conversionThreshold": 0.97}}"#.utf8).write(to: url)
        let policies = AppPolicies.load(from: url)
        #expect(policies.policy(for: "com.apple.Terminal").enabled == false)
        #expect(policies.policy(for: "com.jetbrains.intellij").conversionThreshold == 0.97)
        #expect(AppPolicies.load(from: url.appendingPathExtension("missing")).overrides.isEmpty)
    }

    /// Of two prefixes that match, the longer one is the app's, every time (it was whichever the
    /// dictionary listed first, which changed from launch to launch).
    @Test func theLongestPrefixWins() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-apps-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        // Enough other entries that the dictionary's order varies between the loads.
        let others = (0..<40).map { #""com.example.app\#($0)": {"enabled": false}"# }.joined(separator: ", ")
        try Data(#"{"com.": {"conversionThreshold": 0.5}, "com.jetbrains.": {"conversionThreshold": 0.97}, \#(others)}"#.utf8).write(to: url)
        for _ in 0..<50 {
            let policies = AppPolicies.load(from: url)
            #expect(policies.policy(for: "com.jetbrains.goland").conversionThreshold == 0.97)
            #expect(policies.policy(for: "com.apple.Terminal").conversionThreshold == 0.5)
        }
    }

    /// An app's entry changes only the keys it names; the rest follows the user's default.
    @Test func appEntriesSitOnTheDefault() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-apps-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"*": {"switchKeys": ["escape"]}, "com.mitchellh.ghostty": {"conversionThreshold": 0.97}, "com.example.Game": {"enabled": false}}"#.utf8).write(to: url)
        let policies = AppPolicies.load(from: url)
        #expect(policies.defaultPolicy == AppPolicy(switchKeys: [.escape]))
        #expect(policies.policy(for: "com.mitchellh.ghostty") == AppPolicy(conversionThreshold: 0.97, switchKeys: [.escape]))
        #expect(policies.policy(for: "com.example.Game") == AppPolicy(enabled: false, switchKeys: [.escape]))
        #expect(policies.policy(for: "com.apple.Terminal") == AppPolicy(switchKeys: [.escape]))
        #expect(policies.apps == ["com.example.Game", "com.mitchellh.ghostty"])
    }

    /// Holding the word after Space is an app's own choice, and only that key is written for it.
    @Test func holdSpaceIsPerApp() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("araso-apps-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(#"{"com.mitchellh.ghostty": {"holdSpace": true}}"#.utf8).write(to: url)
        var policies = AppPolicies.load(from: url)
        #expect(policies.policy(for: "com.mitchellh.ghostty") == AppPolicy(holdSpace: true))
        #expect(policies.policy(for: "com.apple.TextEdit") == .standard)
        policies.set(AppPolicy(holdSpace: true), for: "com.apple.Terminal")
        #expect(policies.overrides["com.apple.Terminal"] == AppPolicy.Override(holdSpace: true))
        // Written and read back (Override's Codable names each key).
        try policies.save(to: url)
        #expect(AppPolicies.load(from: url).policy(for: "com.apple.Terminal") == AppPolicy(holdSpace: true))
    }
}

@MainActor @Suite struct SessionPolicyTests {
    let field = FakeTextField()
    let learning: DictionaryEngine
    let session: InputSession

    init() {
        let dir = FileManager.default.temporaryDirectory
        learning = DictionaryEngine(base: splitting, storeURL: dir.appendingPathComponent("araso-lex-\(UUID().uuidString).json"))
        let policies = AppPolicies(overrides: ["*": .init(switchKeys: [.escape, .shiftEscape]),
                                               "test.strict": .init(conversionThreshold: 0.9999),
                                               "test.off": .init(enabled: false)])
        session = InputSession(engine: learning, policies: policies)
    }

    func type(_ s: String) {
        // Keys the input method passes on are typed by the app, as in a real text field.
        for ch in s {
            let handled = ch.isLetter ? session.handle(.letter(ch), client: field) : session.handle(.printable(ch), client: field)
            if !handled { field.insertText(String(ch), replacing: nil) }
        }
    }

    @Test func strictAppKeepsUncertainWordsEnglish() {
        session.activate(app: "test.strict")
        type("dhsmf ")
        #expect(field.text == "dhsmf ")
    }

    @Test func disabledAppPassesKeysThrough() {
        session.activate(app: "test.off")
        #expect(!session.handle(.letter("d"), client: field))
        #expect(field.text.isEmpty)
    }

    @Test func escCyclesMixedWordAfterCommit() {
        type("githubdp ")
        #expect(field.text == "github에 ")
        // The garbled Korean reading (햐소ㅕㅠ에) is skipped: github에 ↔ githubdp.
        session.handle(.escape, client: field)
        #expect(field.text == "githubdp ")
        session.handle(.escape, client: field)
        #expect(field.text == "github에 ")
    }

    @Test func correctionCountsOnceWithTheFinalChoice() {
        session.activate(app: "com.example.chat")
        type("hello ")
        session.handle(.escape, client: field)   // hello → ㅗ디ㅣㅐ
        #expect(learning.pending.isEmpty)         // window still open
        type("x")                                 // any other key closes it
        #expect(learning.pending == ["hello": .korean])
    }

    @Test func nothingCountsWhenTheWordIsFlippedBack() {
        type("hello ")
        session.handle(.escape, client: field)
        session.handle(.escape, client: field)
        type("x")
        #expect(learning.pending.isEmpty)
    }

    @Test func sessionMultiWordContextPreservesSentenceAndUpdatesInPlaceOnCycle() {
        type("ajwlgkwl akfrh rebase go wntpdy ")
        #expect(field.text == "머지하지 말고 rebase 해 주세요 ")
    }

    @Test func cyclingLastWordUpdatesRecentLanguagesInPlace() {
        type("ajwlgkwl akfrh rebase ")
        #expect(session.recentLanguages == [.korean, .korean, .english])
        #expect(session.earlierLanguage == .korean)
        _ = session.handle(.escape, client: field)
        #expect(session.recentLanguages == [.korean, .korean, .korean])
        #expect(session.earlierLanguage == nil)
        _ = session.handle(.escape, client: field)
        #expect(session.recentLanguages == [.korean, .korean, .english])
        #expect(session.earlierLanguage == .korean)
    }

    @Test func fixingTypedWordAppendsRecentLanguageAndMultiWordFixUpdatesAll() {
        field.insertsOverMarked = true
        // Fixing a newly typed word (switch + → starts a whole-word fix, Enter confirms it) appends
        // its language instead of overwriting the previous word.
        type("ajwlgkwl akfrh rebase")
        #expect(session.handle(.cycle, client: field))
        #expect(session.handle(.right, client: field))
        #expect(session.handle(.enter, client: field))
        #expect(session.recentLanguages == [.korean, .korean, .korean])

        // Fixing two already-committed words to English updates both tail entries.
        let field2 = FakeTextField()
        field2.insertsOverMarked = true
        session.activate(app: nil)
        for ch in "ajwlgkwl akfrh dkssud " {
            let handled = ch.isASCII && ch.isLetter ? session.handle(.letter(ch), client: field2)
                                                    : session.handle(.printable(ch), client: field2)
            if !handled { field2.insertText(String(ch), replacing: nil) }
        }
        #expect(session.recentLanguages == [.korean, .korean, .korean])
        field2.cursor = 5 // inside `말고` (2nd of 3 words)
        #expect(session.handle(.cycle, client: field2))
        #expect(session.handle(.right, client: field2)) // grow clause to cover `말고 안녕` (2 words)
        #expect(session.handle(.enter, client: field2))
        #expect(session.recentLanguages == [.korean, .english, .english])
        #expect(session.earlierLanguage == nil)

        // Fixing the just-committed word (`startFixingCommitted`: switch + → + Enter) replaces the
        // existing tail entry rather than appending a duplicate.
        let field3 = FakeTextField()
        field3.insertsOverMarked = true
        session.activate(app: nil)
        for ch in "hello akfrh dkssud " {
            let handled = ch.isASCII && ch.isLetter ? session.handle(.letter(ch), client: field3)
                                                    : session.handle(.printable(ch), client: field3)
            if !handled { field3.insertText(String(ch), replacing: nil) }
        }
        #expect(session.recentLanguages == [.english, .korean, .korean])
        #expect(session.handle(.cycle, client: field3))  // 안녕 → dkssud (English)
        #expect(session.handle(.right, client: field3))  // enters startFixingCommitted
        #expect(session.handle(.enter, client: field3))
        #expect(session.recentLanguages == [.english, .korean, .english])
        #expect(session.earlierLanguage == nil)
    }

    @Test func japaneseConversionRecordsRecentLanguageOnceAndNotOnCancel() {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("araso-conv-ctx-\(UUID().uuidString).json")
        let engine = DictionaryEngine(base: SplittingEngine(base: trilingual, english: trilingual.english, japanese: trilingual.segmenter),
                                      english: trilingual.english, korean: trilingual.korean, japaneseParticles: true, storeURL: store)
        let jaSession = InputSession(engine: engine, converter: FakeConverter(), japaneseEnabled: true)
        let jaField = FakeTextField()
        func jaType(_ s: String) {
            for ch in s {
                let handled = ch.isASCII && ch.isLetter ? jaSession.handle(.letter(ch), client: jaField)
                                                        : jaSession.handle(.printable(ch), client: jaField)
                if !handled { jaField.insertText(String(ch), replacing: nil) }
            }
        }

        // Cancelling conversion with Esc leaves `recentLanguages` untouched, and committing via Enter pushes once.
        jaType("ajwlgkwl akfrh kyouha ")
        #expect(jaSession.recentLanguages == [.korean, .korean])
        _ = jaSession.handle(.escape, client: jaField)
        #expect(jaSession.recentLanguages == [.korean, .korean])
        jaType(" ")
        _ = jaSession.handle(.enter, client: jaField)
        #expect(jaSession.recentLanguages == [.korean, .korean, .japanese])

        // Committing conversion by typing the next letter also pushes once (not twice).
        jaField.text = ""; jaField.cursor = 0
        jaSession.activate(app: nil)
        jaType("ajwlgkwl akfrh kyouha ")
        #expect(jaSession.recentLanguages == [.korean, .korean])
        jaType("d") // commits conversion, starts typing next word
        #expect(jaSession.recentLanguages == [.korean, .korean, .japanese])

        // Deleting a 1-character kana-forms conversion to empty does not push a bogus `.japanese` entry.
        let jaSession2 = InputSession(engine: engine, converter: FakeConverter(), japaneseEnabled: true)
        let jaField2 = FakeTextField()
        for ch in "hello world " {
            let handled = ch.isASCII && ch.isLetter ? jaSession2.handle(.letter(ch), client: jaField2)
                                                    : jaSession2.handle(.printable(ch), client: jaField2)
            if !handled { jaField2.insertText(String(ch), replacing: nil) }
        }
        #expect(jaSession2.recentLanguages == [.english, .english])
        _ = jaSession2.handle(.letter("a"), client: jaField2)
        for _ in 0..<3 where jaSession2.previewLanguage != .japanese {
            _ = jaSession2.handle(.cycle, client: jaField2)
        }
        _ = jaSession2.handle(.katakana, client: jaField2) // opens 1-char kana-forms conversion (ア)
        #expect(jaSession2.conversion != nil)
        _ = jaSession2.handle(.delete, client: jaField2)   // deletes to empty string
        #expect(jaSession2.conversion == nil)
        #expect(jaSession2.recentLanguages == [.english, .english])
    }
}
