import Foundation

/// The few messages of Mozc's session protocol (`protocol/commands.proto`, `candidate_window.proto`)
/// that `GoogleJapaneseConverter` sends to Google Japanese Input's converter, encoded by hand: a
/// request is a `commands.Input`, the reply its `commands.Output`.
enum Mozc {
    enum Command: UInt64 { case createSession = 1, deleteSession = 2, sendKey = 3, sendCommand = 5 }
    enum SessionCommand: UInt64 { case revert = 1, submit = 2, selectCandidate = 3, submitCandidate = 7 }
    enum SpecialKey: UInt64 { case space = 4 }

    struct Input {
        var command: Command
        var session: UInt64?
        var specialKey: SpecialKey?
        /// Text typed as it is (`input_style` AS_IS, in hiragana mode), not read as romaji.
        var text: String?
        var sessionCommand: SessionCommand?
        var candidateID: Int32?

        static func key(_ key: SpecialKey) -> Input { Input(command: .sendKey, specialKey: key) }
        static func type(_ text: String) -> Input { Input(command: .sendKey, text: text) }
        static func session(_ command: SessionCommand, candidate: Int32? = nil) -> Input {
            Input(command: .sendCommand, sessionCommand: command, candidateID: candidate)
        }

        func encoded() -> [UInt8] {
            var input = Protobuf.Writer()
            input.varint(1, command.rawValue)
            if let session { input.varint(2, session) }
            if specialKey != nil || text != nil {
                input.message(3) { key in
                    if let specialKey { key.varint(3, specialKey.rawValue) }
                    if let text {
                        key.string(5, text)
                        key.varint(6, 1) // AS_IS
                        key.varint(7, 1) // HIRAGANA
                    }
                }
            }
            if let sessionCommand {
                input.message(4) { command in
                    command.varint(1, sessionCommand.rawValue)
                    if let candidateID { command.varint(2, UInt64(bitPattern: Int64(candidateID))) }
                }
            }
            return input.bytes
        }
    }

    struct Output: Equatable {
        struct Segment: Equatable {
            var value: String
            var key: String
            var highlighted: Bool
        }
        struct Word: Equatable {
            /// Negative for the reading's own forms (ひらがな, カタカナ, half and full width).
            var id: Int32
            var value: String
            /// The reading a suggestion covers; empty when it is the one typed. For a conversion
            /// it is the clause's content word only (きょう for 今日は): the segment has the clause's.
            var key: String
        }
        enum Category: UInt64 { case conversion = 0, prediction = 1, suggestion = 2 }

        var session: UInt64?
        var failed = false
        var segments: [Segment] = []
        var words: [Word] = []
        var category: Category = .conversion
        var result: String?

        var preedit: String { segments.map(\.value).joined() }

        /// Nil for bytes that aren't an Output, an empty reply (the converter's answer to a request
        /// it couldn't read), or one with a broken message inside: read as empty, it would pass for
        /// a reading with no conversion.
        init?(_ bytes: [UInt8]) {
            guard !bytes.isEmpty, let fields = Protobuf.fields(bytes) else { return nil }
            for field in fields {
                switch field.number {
                case 1: session = field.varint
                case 4:
                    guard let parts = field.fields else { return nil }
                    result = parts.first { $0.number == 2 }?.string
                case 5:
                    guard let list = field.fields else { return nil }
                    segments = []
                    for segment in list where segment.number == 2 {
                        guard let parts = segment.fields else { return nil }
                        segments.append(Segment(value: parts.first { $0.number == 4 }?.string ?? "",
                                                key: parts.first { $0.number == 6 }?.string ?? "",
                                                highlighted: parts.first { $0.number == 3 }?.varint == 2))
                    }
                case 11: failed = field.varint == 1
                case 14:
                    guard let list = field.fields else { return nil }
                    category = list.first { $0.number == 3 }?.varint.flatMap(Category.init) ?? .conversion
                    words = []
                    for word in list where word.number == 2 {
                        guard let parts = word.fields else { return nil }
                        // A candidate with no text shows nothing.
                        guard let value = parts.first(where: { $0.number == 4 })?.string, !value.isEmpty else { continue }
                        words.append(Word(id: Int32(truncatingIfNeeded: parts.first { $0.number == 1 }?.varint ?? 0),
                                          value: value, key: parts.first { $0.number == 3 }?.string ?? ""))
                    }
                default: break
                }
            }
        }
    }
}

/// Protocol buffers' wire format, as much as `Mozc` needs.
enum Protobuf {
    struct Writer {
        private(set) var bytes: [UInt8] = []

        private mutating func raw(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                bytes.append(UInt8(value & 0x7f) | 0x80)
                value >>= 7
            }
            bytes.append(UInt8(value))
        }

        mutating func varint(_ number: Int, _ value: UInt64) {
            raw(UInt64(number) << 3)
            raw(value)
        }

        mutating func data(_ number: Int, _ value: [UInt8]) {
            raw(UInt64(number) << 3 | 2)
            raw(UInt64(value.count))
            bytes += value
        }

        mutating func string(_ number: Int, _ value: String) { data(number, Array(value.utf8)) }

        mutating func message(_ number: Int, _ build: (inout Writer) -> Void) {
            var message = Writer()
            build(&message)
            data(number, message.bytes)
        }

        /// A group: the converter's tests write Preedit's segments as it does.
        mutating func group(_ number: Int, _ build: (inout Writer) -> Void) {
            raw(UInt64(number) << 3 | 3)
            build(&self)
            raw(UInt64(number) << 3 | 4)
        }
    }

    struct Field {
        enum Value { case varint(UInt64), bytes(ArraySlice<UInt8>), group([Field]), fixed }
        var number: Int
        var value: Value

        var varint: UInt64? { if case .varint(let v) = value { v } else { nil } }
        var string: String? { if case .bytes(let b) = value { String(decoding: b, as: UTF8.self) } else { nil } }
        /// A nested message, or a group (Preedit's segments are one).
        var fields: [Field]? {
            switch value {
            case .bytes(let b): Protobuf.fields(Array(b))
            case .group(let fields): fields
            default: nil
            }
        }
    }

    /// The fields of a message, or nil where the bytes break the format.
    static func fields(_ bytes: [UInt8]) -> [Field]? {
        var at = 0
        func varint() -> UInt64? {
            var value: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard at < bytes.count else { return nil }
                let byte = bytes[at]
                at += 1
                value |= UInt64(byte & 0x7f) << UInt64(shift)
                if byte < 0x80 { return value }
            }
            return nil
        }
        func skip(_ count: Int) -> Bool {
            guard count >= 0, count <= bytes.count - at else { return false }
            at += count
            return true
        }
        func read(group: Int?, depth: Int) -> [Field]? {
            guard depth < 32 else { return nil }
            var fields: [Field] = []
            while at < bytes.count {
                guard let tag = varint(), tag >> 3 > 0, tag >> 3 <= UInt64(Int32.max) else { return nil }
                let number = Int(tag >> 3)
                switch tag & 7 {
                case 0:
                    guard let value = varint() else { return nil }
                    fields.append(Field(number: number, value: .varint(value)))
                case 1: guard skip(8) else { return nil }; fields.append(Field(number: number, value: .fixed))
                case 5: guard skip(4) else { return nil }; fields.append(Field(number: number, value: .fixed))
                case 2:
                    guard let length = varint(), length <= UInt64(bytes.count - at) else { return nil }
                    let start = at
                    at += Int(length)
                    fields.append(Field(number: number, value: .bytes(bytes[start..<at])))
                case 3:
                    guard let inner = read(group: number, depth: depth + 1) else { return nil }
                    fields.append(Field(number: number, value: .group(inner)))
                case 4:
                    return number == group ? fields : nil
                default: return nil
                }
            }
            return group == nil ? fields : nil
        }
        return read(group: nil, depth: 0)
    }
}
