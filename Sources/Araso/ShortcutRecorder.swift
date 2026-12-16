import AppKit
import ArasoCore
import Carbon
import SwiftUI

/// Records the next shortcut typed in the settings window, or where asked a right modifier tapped on
/// its own. One that can't be used says why and keeps recording; Esc alone cancels.
@MainActor final class ShortcutRecorder: ObservableObject {
    @Published private(set) var recording = false
    /// Why the key just typed can't be used.
    @Published private(set) var problem: String?
    private var monitor: Any?
    /// The one recording: each monitor sees every key of the window, so starting another row's ends it.
    private static weak var current: ShortcutRecorder?
    /// The modifier that went down last, while no key came with it.
    private var lone: UInt16?

    /// `check` answers why a key can't be used, or nil. Without `tap`, a lone modifier records nothing.
    func start(tap: ((PauseKey.Tap) -> String?)? = nil, check: @escaping (PauseKey.Shortcut) -> String?,
               done: @escaping (PauseKey) -> Void) {
        Self.current?.stop()
        Self.current = self
        stop()
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            let modifiers = KeyModifiers(event.modifierFlags)
            if event.type == .flagsChanged {
                modifierChanged(event.keyCode, modifiers, tap: tap, done: done)
                return event
            }
            lone = nil
            if event.keyCode == 53, modifiers.isEmpty {
                stop()
                return nil
            }
            let shortcut = PauseKey.Shortcut(keyCode: event.keyCode, modifiers: modifiers, key: Self.keyName(event))
            problem = check(shortcut)
            if problem == nil {
                stop()
                done(.shortcut(shortcut))
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        lone = nil
        recording = false
        problem = nil
    }

    private func modifierChanged(_ keyCode: UInt16, _ modifiers: KeyModifiers, tap: ((PauseKey.Tap) -> String?)?,
                                 done: (PauseKey) -> Void) {
        guard modifiers.isEmpty else {
            lone = modifiers.rawValue.nonzeroBitCount == 1 ? keyCode : nil
            return
        }
        guard let key = lone else { return }
        lone = nil
        if key == keyCode, let tap, let chosen = PauseKey.Tap.allCases.first(where: { $0.keyCode == key }) {
            problem = tap(chosen)
            if problem == nil {
                stop()
                done(.tap(chosen))
            }
        } else {
            // macOS takes its own shortcuts (⌃Space) before any window sees the key.
            problem = L("Only a modifier came. If you pressed another key with it, macOS uses that shortcut: turn it off in System Settings → Keyboard → Keyboard Shortcuts.")
        }
    }

    /// The key as printed on it: "P", "F5", "Space", "←".
    private static func keyName(_ event: NSEvent) -> String {
        if let index = PauseKey.Shortcut.functionKeys.firstIndex(of: event.keyCode) { return "F\(index + 1)" }
        let named: [UInt16: String] = [49: "Space", 36: "↩", 76: "⌤", 48: "⇥", 51: "⌫", 117: "⌦", 53: "⎋",
                                       123: "←", 124: "→", 125: "↓", 126: "↑",
                                       115: "↖", 119: "↘", 116: "⇞", 121: "⇟"]
        if let name = named[event.keyCode] { return name }
        return event.charactersIgnoringModifiers?.uppercased() ?? "#\(event.keyCode)"
    }

    /// Records a switch key: anything the pause key isn't, nor a kana key while Japanese is used.
    func startSwitchKey(pauseKey: PauseKey, japanese: Bool, done: @escaping (SwitchKey) -> Void) {
        let pauses = L("This key pauses. Choose another pause key first.")
        start(tap: { pauseKey == .tap($0) ? pauses : nil }, check: { shortcut in
            switch shortcut.switchProblem(pauseKey: pauseKey, japanese: japanese) {
            case .types?: return L("Add ⌘, ⌃ or ⌥: without one the key types. F-keys can go alone.")
            case .arasos?: return L("%@ types hiragana or katakana.", shortcut.display)
            case .pauseKey?, .switchKey?: return pauses
            case nil: return nil
            }
        }, done: { if let key = $0.switchKey { done(key) } })
    }
}

/// The shortcuts turned on in System Settings → Keyboard → Keyboard Shortcuts.
enum SystemShortcuts {
    static func uses(_ shortcut: PauseKey.Shortcut) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        var modifiers = 0
        if shortcut.modifiers.contains(.command) { modifiers |= cmdKey }
        if shortcut.modifiers.contains(.option) { modifiers |= optionKey }
        if shortcut.modifiers.contains(.shift) { modifiers |= shiftKey }
        if shortcut.modifiers.contains(.control) { modifiers |= controlKey }
        let mask = cmdKey | optionKey | shiftKey | controlKey
        return keys.contains { key in
            (key[kHISymbolicHotKeyEnabled] as? Bool) == true
                && (key[kHISymbolicHotKeyCode] as? Int) == Int(shortcut.keyCode)
                && ((key[kHISymbolicHotKeyModifiers] as? Int) ?? 0) & mask == modifiers
        }
    }
}

/// Says which of the recorded switch keys macOS may take first (⌃Space, the previous input source).
struct SystemShortcutNote: View {
    let keys: Set<SwitchKey>

    private var shared: [String] {
        SwitchKey.list(keys).compactMap {
            guard case .shortcut(let shortcut) = $0, SystemShortcuts.uses(shortcut) else { return nil }
            return shortcut.display
        }
    }

    var body: some View {
        let shared = shared
        if !shared.isEmpty {
            RecorderProblem(text: L("macOS uses %@ too and may take it first. Turn that off in System Settings → Keyboard → Keyboard Shortcuts.",
                                    shared.joined(separator: ", ")))
        }
    }
}

/// Says which of the recorded switch keys would turn Japanese into kana: recorded with Japanese off,
/// which was turned on since.
struct KanaKeyNote: View {
    let keys: Set<SwitchKey>
    let japanese: Bool

    private var shared: [String] {
        SwitchKey.list(keys).compactMap {
            guard japanese, case .shortcut(let shortcut) = $0, shortcut.typesKana() else { return nil }
            return shortcut.display
        }
    }

    var body: some View {
        let shared = shared
        if !shared.isEmpty {
            RecorderProblem(text: L("%@ switches languages, so it doesn't type hiragana or katakana.", shared.joined(separator: ", "))
                            + " " + L("⌃J and F6 type hiragana, ⌃K and F7 katakana: use the other one."))
        }
    }
}

/// Where a shortcut is being typed: a field with the focus ring, as macOS's own recorders.
struct RecorderField: View {
    static let width: CGFloat = 150
    let problem: Bool
    let cancel: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 4) {
            Text(L("Type a shortcut"))
                .foregroundStyle(problem ? Seam.warning : Seam.ink3)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(action: cancel) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(L("Cancel (Esc)"))
                .accessibilityLabel(L("Cancel"))
        }
        .padding(.leading, 8).padding(.trailing, 4)
        .frame(width: Self.width, height: 22)
        .background(shape.fill(Seam.card))
        .overlay(shape.strokeBorder(problem ? Seam.warning : Seam.blue, lineWidth: 2))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Type a shortcut"))
    }
}

/// A warning under a recorder: why the key just typed can't be used.
struct RecorderProblem: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12)).foregroundStyle(Seam.warning)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The switch keys recorded besides the ones always offered, each with a button that takes it out,
/// and the button that records another.
struct RecordedSwitchKeys: View {
    let selection: Set<SwitchKey>
    let pauseKey: PauseKey
    /// Japanese is used somewhere (`SettingsModel.japaneseUsed`).
    let japanese: Bool
    let set: (SwitchKey, Bool) -> Void
    @StateObject private var recorder = ShortcutRecorder()

    private var recorded: [SwitchKey] { SwitchKey.list(selection.subtracting(SwitchKey.offered)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(recorded, id: \.self) { key in
                    HStack(spacing: 2) {
                        Keycap(key: key, on: true).help(key.help)
                        Button { set(key, false) } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help(L("Remove"))
                            .accessibilityLabel(L("Remove %@", key.displayName))
                    }
                }
                if recorder.recording {
                    RecorderField(problem: recorder.problem != nil) { recorder.stop() }
                } else {
                    Button(L("Choose Your Own…")) {
                        recorder.startSwitchKey(pauseKey: pauseKey, japanese: japanese) { set($0, true) }
                    }
                    .help(L("A shortcut, an F-key, or the right ⌘ or ⌃ tapped alone."))
                }
            }
            if let problem = recorder.problem {
                RecorderProblem(text: problem)
            } else {
                SystemShortcutNote(keys: selection)
                KanaKeyNote(keys: selection, japanese: japanese)
            }
        }
        .onDisappear { recorder.stop() }
        // Recording checks keys against these as they were when it started.
        .onChange(of: pauseKey) { _ in recorder.stop() }
        .onChange(of: japanese) { _ in recorder.stop() }
    }
}
