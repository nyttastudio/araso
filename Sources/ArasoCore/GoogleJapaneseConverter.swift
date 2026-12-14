import Foundation

#if canImport(Darwin)

/// Google Japanese Input's own converter, the process its input method converts with, asked over
/// Mozc's session protocol (`Mozc`): its dictionary, and its learning, which this shares both ways
/// (a choice made here ranks first in Google Japanese Input too, and the other way round).
///
/// `init` returns nil where Google Japanese Input isn't installed. Where its converter stops
/// answering, `fallback` (macOS's engine) converts instead, at once and for `pause`, so a converter
/// that hangs costs one `timeout`, not one per key. Nothing here asks the converter to change its
/// settings or clear what it learned: it is the user's Japanese input method as well.
@MainActor
public final class GoogleJapaneseConverter: JapaneseConverter {
    private let transport: MozcTransport
    private let fallback: JapaneseConverter?
    private var session: UInt64?
    /// Until when requests go to `fallback` without asking the converter.
    private var pausedUntil: Date?
    /// The reading `fallback` gave the last candidates for, so `moreCandidates` (asked right after,
    /// on the same turn) goes to it too. `learn` reads where the candidate came from instead.
    private var lastFallbackKana: String?
    var now: () -> Date = Date.init
    /// Whether the session has something typed or converted, which a REVERT cancels. Never sent
    /// otherwise: with nothing typed, REVERT takes back what the last commit taught the converter.
    private var composing = false

    public convenience init?(fallback: JapaneseConverter?) {
        guard let transport = MachMozcTransport() else { return nil }
        self.init(transport: transport, fallback: fallback)
    }

    /// Whether Google Japanese Input is installed, without starting its converter (the settings
    /// window offers it only then).
    nonisolated public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Input Methods/GoogleJapaneseInput.app")
    }

    /// The converter starts on demand (launchd, at the lookup), so the first session may wait for it,
    /// up to `startTimeout`; one that doesn't come starts the pause rather than giving up for good.
    init(transport: MozcTransport, fallback: JapaneseConverter?) {
        self.transport = transport
        self.fallback = fallback
        _ = createSession(timeout: Self.startTimeout)
    }

    isolated deinit {
        if let session { _ = transport.call(Mozc.Input(command: .deleteSession, session: session).encoded(), timeout: Self.timeout) }
    }

    /// Milliseconds a request may wait to be sent, and again for its reply; a conversion takes 1–3
    /// (7 at most over 80, measured).
    nonisolated static let timeout: Int32 = 50
    /// Milliseconds the first session may take while the converter starts.
    nonisolated static let startTimeout: Int32 = 1000
    /// How long the converter isn't asked after it didn't answer.
    static let pause: TimeInterval = 30

    private var paused: Bool {
        guard let pausedUntil else { return false }
        if now() < pausedUntil { return true }
        self.pausedUntil = nil
        return false
    }

    /// No reply: what was sent may or may not have happened, so the session is dropped unasked
    /// (a REVERT sent to it with nothing typed would take back a commit) and the converter rests.
    private func failed() {
        session = nil
        composing = false
        pausedUntil = now().addingTimeInterval(Self.pause)
    }

    public func candidates(for kana: String) -> [ConversionCandidate] {
        guard !kana.isEmpty else { return [] }
        if !paused, let candidates = googleCandidates(for: kana), !paused {
            lastFallbackKana = nil
            return candidates
        }
        lastFallbackKana = kana
        return (fallback?.candidates(for: kana)
            ?? [kana, RomajiComposer.katakana(kana)].map { ConversionCandidate(text: $0, kanaCount: kana.count) })
            .map(\.fallbacks)
    }

    public func moreCandidates(for kana: String) -> [ConversionCandidate] {
        lastFallbackKana == kana ? (fallback?.moreCandidates(for: kana) ?? []).map(\.fallbacks) : []
    }

    /// Nil where the converter didn't convert the reading, for `fallback` to: with nothing
    /// composed or no clause on Space it answers in a way this can't read (its protocol changed),
    /// and rests; a conversion of other keys (a digit's width: ３じ as 3じ) is only this reading's.
    private func googleCandidates(for kana: String) -> [ConversionCandidate]? {
        defer { cancel() }
        guard let typed = type(kana) else { return nil }
        guard !typed.segments.isEmpty else { failed(); return nil }
        guard let converted = send(.key(.space)) else { return nil }
        guard let first = converted.segments.first else { failed(); return nil }
        guard first.highlighted, converted.segments.map(\.key).joined() == kana else { return nil }
        // Suggestions for what was typed: the reading itself (今日はいい天気) or a completion of it
        // (ユーチューブ for ゆーちゅ), which comes after the reading's own candidates (しょう: 承認
        // after 賞, 小) and before a first clause's (ユー of ゆー|ちゅ).
        let suggested = typed.category == .suggestion ? typed.words : []
        let completions = suggested.filter { $0.key.count > kana.count && $0.key.hasPrefix(kana) }
            .map { ConversionCandidate(text: $0.value, kanaCount: kana.count, isPrediction: true) }
        // The conversion first: what Google Japanese Input shows on Space, clause by clause.
        var out = [ConversionCandidate(text: converted.preedit, kanaCount: kana.count)]
        out += suggested.filter { $0.key.isEmpty || $0.key == kana }
            .map { ConversionCandidate(text: $0.value, kanaCount: kana.count) }
        let words = converted.words.filter { $0.id >= 0 }.map { ConversionCandidate(text: $0.value, kanaCount: first.key.count) }
        out += converted.segments.count == 1 ? words + completions : completions + words
        // The reading itself, in hiragana and katakana, is always available.
        out += [kana, RomajiComposer.katakana(kana)].map { ConversionCandidate(text: $0, kanaCount: kana.count) }
        // English typed inside the phrase stays as typed (google, not Google).
        out = out.map { candidate in
            let reading = String(kana.prefix(candidate.kanaCount))
            return ConversionCandidate(text: AppleJapaneseConverter.keepingEnglish(of: reading, in: candidate.text),
                                       kanaCount: candidate.kanaCount, isPrediction: candidate.isPrediction)
        }
        // The candidate window shows text only: one row per text.
        var shown = Set<String>()
        return out.filter { shown.insert($0.text).inserted }
    }

    /// Commits the candidate in the converter, as choosing it in Google Japanese Input would, so it
    /// learns it there: the conversion as it is, a candidate of the reading as one clause, or a
    /// suggestion. Anything else (a text replacement, a number kept as typed) teaches nothing.
    public func learn(_ candidate: ConversionCandidate, for kana: String) {
        if candidate.fromFallback { return fallback?.learn(candidate, for: kana) ?? () }
        let reading = String(kana.prefix(candidate.kanaCount))
        // Google's candidate, but it stopped answering since: nothing, rather than macOS's learning it.
        guard !reading.isEmpty, !paused else { return }
        defer { cancel() }
        let wanted = { (value: String) in AppleJapaneseConverter.keepingEnglish(of: reading, in: value) == candidate.text }
        if !candidate.isPrediction, type(reading) != nil, let converted = send(.key(.space)),
           converted.segments.map(\.key).joined() == reading {
            if wanted(converted.preedit) {
                submit(.session(.submit))
                return
            }
            // Only where the converter reads it as one clause too: growing a clause over the next
            // teaches it that boundary, which learning the old conversion back didn't undo.
            if converted.segments.count == 1, let word = converted.words.first(where: { wanted($0.value) }),
               let selected = send(.session(.selectCandidate, candidate: word.id)), selected.preedit == word.value {
                submit(.session(.submit))
                return
            }
        }
        if let typed = type(reading), typed.category == .suggestion,
           let word = typed.words.first(where: { wanted($0.value) }) {
            submit(.session(.submitCandidate, candidate: word.id))
        }
    }

    /// The converter keeps what it learns itself.
    public func save() { fallback?.save() }

    /// The reading typed into an empty composition.
    private func type(_ text: String) -> Mozc.Output? {
        cancel()
        guard !composing else { return nil }
        let typed = send(.type(text))
        // No reply drops the session (`failed`), so there is nothing left to cancel.
        composing = typed.map { !$0.segments.isEmpty } ?? false
        return typed
    }

    private func cancel() {
        if composing, send(.session(.revert)) != nil { composing = false }
    }

    private func submit(_ input: Mozc.Input) {
        if send(input) != nil { composing = false }
    }

    /// One request in this converter's session, made again (and the session with it) once when the
    /// converter lost it: it restarted, or dropped the session after a long idle time. No reply, one
    /// that can't be read, or the new session refused too, isn't tried again: it pauses the converter.
    private func send(_ input: Mozc.Input) -> Mozc.Output? {
        for _ in 0..<2 {
            guard !paused, let session = session ?? createSession(timeout: Self.timeout) else { return nil }
            var input = input
            input.session = session
            guard let reply = transport.call(input.encoded(), timeout: Self.timeout).flatMap(Mozc.Output.init) else {
                failed()
                return nil
            }
            if !reply.failed { return reply }
            self.session = nil
            composing = false
        }
        failed()
        return nil
    }

    private func createSession(timeout: Int32) -> UInt64? {
        guard let reply = transport.call(Mozc.Input(command: .createSession).encoded(), timeout: timeout).flatMap(Mozc.Output.init) else {
            failed()
            return nil
        }
        session = reply.failed ? nil : reply.session
        if session == nil { failed() }
        return session
    }
}

/// Requests to Mozc's converter and its replies, as bytes.
@MainActor
protocol MozcTransport: AnyObject {
    func call(_ request: [UInt8], timeout: Int32) -> [UInt8]?
}

/// Google Japanese Input's converter over Mach messages, as Mozc's own client talks to it
/// (`ipc/mach_ipc.cc`): the request and the reply each in one out-of-line buffer, `msgh_id` the
/// protocol version. launchd starts the converter when the port is looked up.
@MainActor
final class MachMozcTransport: MozcTransport {
    private static let service = "com.google.inputmethod.Japanese.Converter.session"
    private static let protocolVersion: Int32 = 3
    /// Header (24), body (4), OOL descriptor (16, packed to 4 bytes), and Mozc's count after it.
    private static let messageSize = 48

    private typealias LookUp = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>) -> kern_return_t
    /// `servers/bootstrap.h` isn't imported into Swift.
    private static let lookUp: LookUp? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up")
        .map { unsafeBitCast($0, to: LookUp.self) }
    private var server: mach_port_t = 0

    init?() {
        guard Self.lookUp != nil, connect() else { return nil }
    }

    isolated deinit { disconnect() }

    private func connect() -> Bool {
        guard let lookUp = Self.lookUp else { return false }
        var port: mach_port_t = 0
        guard lookUp(bootstrap_port, Self.service, &port) == KERN_SUCCESS else { return false }
        server = port
        return true
    }

    private func disconnect() {
        if server != 0 { mach_port_deallocate(mach_task_self_, server) }
        server = 0
    }

    func call(_ request: [UInt8], timeout: Int32) -> [UInt8]? {
        if server == 0 { guard connect() else { return nil } }
        var gone = false
        if let reply = exchange(request, timeout: timeout, gone: &gone) { return reply }
        guard gone else { return nil }
        // The converter quit since the lookup (idle, or updated): look it up again, once, with
        // the time launchd takes to start it.
        disconnect()
        guard connect() else { return nil }
        return exchange(request, timeout: max(timeout, GoogleJapaneseConverter.startTimeout), gone: &gone)
    }

    /// `gone`: the port no longer leads to the converter.
    private func exchange(_ request: [UInt8], timeout: Int32, gone: inout Bool) -> [UInt8]? {
        var reply: mach_port_t = 0
        guard mach_port_allocate(mach_task_self_, MACH_PORT_RIGHT_RECEIVE, &reply) == KERN_SUCCESS else { return nil }
        defer { mach_port_mod_refs(mach_task_self_, reply, MACH_PORT_RIGHT_RECEIVE, -1) }

        var message = [UInt8](repeating: 0, count: Self.messageSize)
        let sent = request.withUnsafeBytes { body in
            message.withUnsafeMutableBytes { m -> kern_return_t in
                let bits = UInt32(MACH_MSG_TYPE_COPY_SEND) | UInt32(MACH_MSG_TYPE_MAKE_SEND) << 8 | MACH_MSGH_BITS_COMPLEX
                m.storeBytes(of: bits, toByteOffset: 0, as: UInt32.self)
                m.storeBytes(of: UInt32(Self.messageSize), toByteOffset: 4, as: UInt32.self)
                m.storeBytes(of: server, toByteOffset: 8, as: mach_port_t.self)
                m.storeBytes(of: reply, toByteOffset: 12, as: mach_port_t.self)
                m.storeBytes(of: Self.protocolVersion, toByteOffset: 20, as: Int32.self)
                m.storeBytes(of: UInt32(1), toByteOffset: 24, as: UInt32.self) // one descriptor
                m.storeBytes(of: UInt64(UInt(bitPattern: body.baseAddress)), toByteOffset: 28, as: UInt64.self)
                // deallocate: no, copy: virtual, type: out of line
                let flags = UInt32(MACH_MSG_VIRTUAL_COPY) << 8 | UInt32(MACH_MSG_OOL_DESCRIPTOR) << 24
                m.storeBytes(of: flags, toByteOffset: 36, as: UInt32.self)
                m.storeBytes(of: UInt32(body.count), toByteOffset: 40, as: UInt32.self)
                m.storeBytes(of: UInt32(body.count), toByteOffset: 44, as: UInt32.self)
                let header = m.baseAddress!.assumingMemoryBound(to: mach_msg_header_t.self)
                let sent = mach_msg(header, MACH_SEND_MSG | MACH_SEND_TIMEOUT, mach_msg_size_t(Self.messageSize), 0,
                                    mach_port_name_t(MACH_PORT_NULL), mach_msg_timeout_t(timeout), mach_port_name_t(MACH_PORT_NULL))
                if sent == MACH_SEND_TIMED_OUT || sent == MACH_SEND_INTERRUPTED {
                    // The kernel gave the message back (a pseudo-receive) with the header as sent:
                    // the reply's send right made for it, the server's reference and a new copy of
                    // the request, which `mach_msg_destroy` frees but for that local right.
                    mach_port_deallocate(mach_task_self_, header.pointee.msgh_local_port)
                    header.pointee.msgh_local_port = mach_port_t(MACH_PORT_NULL)
                    mach_msg_destroy(header)
                }
                return sent
            }
        }
        guard sent == KERN_SUCCESS else {
            gone = sent == MACH_SEND_INVALID_DEST
            return nil
        }

        let capacity = 1024
        var received = [UInt8](repeating: 0, count: capacity)
        return received.withUnsafeMutableBytes { m -> [UInt8]? in
            let header = m.baseAddress!.assumingMemoryBound(to: mach_msg_header_t.self)
            guard mach_msg(header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, mach_msg_size_t(capacity), reply,
                           mach_msg_timeout_t(timeout), mach_port_name_t(MACH_PORT_NULL)) == KERN_SUCCESS else { return nil }
            let complex = m.load(fromByteOffset: 0, as: UInt32.self) & MACH_MSGH_BITS_COMPLEX != 0
            let descriptors = complex ? m.loadUnaligned(fromByteOffset: 24, as: UInt32.self) : 0
            let type = m.loadUnaligned(fromByteOffset: 36, as: UInt32.self) >> 24
            guard descriptors == 1, type == UInt32(MACH_MSG_OOL_DESCRIPTOR) else {
                mach_msg_destroy(header)
                return nil
            }
            let address = m.loadUnaligned(fromByteOffset: 28, as: UInt64.self)
            let size = Int(m.loadUnaligned(fromByteOffset: 40, as: UInt32.self))
            defer { vm_deallocate(mach_task_self_, vm_address_t(address), vm_size_t(size)) }
            guard m.load(fromByteOffset: 20, as: Int32.self) == Self.protocolVersion,
                  size > 0, let start = UnsafeRawPointer(bitPattern: UInt(address)) else { return nil }
            return Array(UnsafeRawBufferPointer(start: start, count: size))
        }
    }
}

#else

/// Google Japanese Input's converter is reached over Mach messages: elsewhere `init` returns nil.
@MainActor
public final class GoogleJapaneseConverter: JapaneseConverter {
    public init?(fallback: JapaneseConverter?) { return nil }
    nonisolated public static var isInstalled: Bool { false }
    public func candidates(for kana: String) -> [ConversionCandidate] { [] }
    public func learn(_ candidate: ConversionCandidate, for kana: String) {}
    public func save() {}
}

#endif
