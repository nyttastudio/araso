// Types test scripts with real key events into the typing pane of Araso's own settings window
// (so they go through the input method) and compares the field's text with the expectation. The
// pane knows whether Araso is the input source in use and has a button to switch to it.
//
// usage: typer <cases.tsv> <Araso.app> [probe]    each line: script<TAB>expected
// probe: the keys of 안녕 + Space on the suite's layout (dkssud on 2-set, the default).
// script: characters as typed; ⏎ Return, ⎋ Esc, ⇧ Shift+Esc, ⌫ Delete, ← → ↑ ↓ arrows, ⇠ ⇢ Shift+←/→;
// ⌘ ⌃ the right one tapped alone, Ⓙ ⌘J, ⑤ F5, ␢ ⇧Space (switch keys of one's own, switchkeys.tsv);
// ◆ right ⌥ held past the long press (lists guesses, `SlipGuesser`);
// 🔒 a terminal starts waiting for a password, 🅡 a full-screen program (vim), 🔓 neither (a shell);
// 🔏 a pty nobody's terminal is in a password's mode (WebDriverAgent's output, #83), until 🔓.
import AppKit
import Carbon

// A pty this process holds open, set as a terminal would be: Araso reads every one of the user's
// ttys (`PasswordPrompt`). 🔒 a line read with echo off (sudo), 🅡 raw keys, 🔓 a line with echo.
// A session of its own has it as its controlling terminal, as a terminal tab's does,
// until this process ends. 🔏 sets a second pty, which no process controls, as 🔒 would.
var ptyMaster: Int32 = 0, ptySlave: Int32 = 0, looseMaster: Int32 = 0, looseSlave: Int32 = 0
precondition(openpty(&ptyMaster, &ptySlave, nil, nil, nil) == 0)
precondition(openpty(&looseMaster, &looseSlave, nil, nil, nil) == 0)
do {
    var attr: posix_spawnattr_t?
    posix_spawnattr_init(&attr)
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    // Perl, without a terminal, starts the session (`/bin/sh` can't), so the session's process was
    // started by one with no terminal, as a terminal tab's is, even when this runs in a terminal.
    // The same as `PasswordPromptTests.terminal`.
    let script = """
        my ($tty, $watch) = @ARGV; defined(my $pid = fork) or die;
        if (!$pid) { POSIX::setsid(); open(my $t, "+<", $tty) or die; sleep 1 while kill 0, $watch; exit }
        waitpid($pid, 0)
        """
    var argv = ["/usr/bin/perl", "-MPOSIX", "-e", script, String(cString: ttyname(ptySlave)), String(getpid())]
        .map { strdup($0) } + [nil]
    var pid: pid_t = 0
    precondition(posix_spawn(&pid, "/usr/bin/perl", nil, &attr, &argv, environ) == 0)
    usleep(300_000)
}
var shellTerminal = termios()
tcgetattr(ptySlave, &shellTerminal)
/// 🔒 and 🅡 set the terminal's pty, 🔏 the loose one, each leaving the other as it is; 🔓 both.
func setTerminal(_ ch: Character) {
    var t = shellTerminal
    if ch == "🔒" { t.c_lflag &= ~tcflag_t(ECHO) }
    if ch == "🅡" { t.c_lflag &= ~tcflag_t(ECHO | ICANON) }
    if ch == "🔏" { t.c_lflag &= ~tcflag_t(ECHO) }
    if ch != "🔏" { tcsetattr(ptySlave, TCSANOW, &t) }
    if ch == "🔏" || ch == "🔓" { tcsetattr(looseSlave, TCSANOW, &t) }
    usleep(100_000)
}

let keyCodes: [Character: (CGKeyCode, Bool)] = {
    var m: [Character: (CGKeyCode, Bool)] = [:]
    let lower: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46,
    ]
    for (c, k) in lower {
        m[c] = (k, false)
        m[Character(c.uppercased())] = (k, true)
    }
    let digits: [Character: CGKeyCode] = ["1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29]
    for (c, k) in digits { m[c] = (k, false) }
    m[" "] = (49, false); m[","] = (43, false); m["."] = (47, false); m["/"] = (44, false); m["?"] = (44, true)
    m["!"] = (18, true); m["-"] = (27, false); m["'"] = (39, false); m[";"] = (41, false)
    m["#"] = (20, true); m["$"] = (21, true); m["%"] = (23, true)
    m["@"] = (19, true); m["_"] = (27, true); m["("] = (25, true); m[")"] = (29, true)
    m["⏎"] = (36, false); m["⎋"] = (53, false); m["⇧"] = (53, true); m["⌫"] = (51, false)
    m["←"] = (123, false); m["→"] = (124, false); m["↓"] = (125, false); m["↑"] = (126, false)
    m["⇠"] = (123, true); m["⇢"] = (124, true)
    return m
}()

func press(_ ch: Character) {
    if "🔒🅡🔓🔏".contains(ch) { return setTerminal(ch) }
    if ch == "◆" { return tap(61, .maskAlternate, held: 600_000, after: 1_000_000) }
    if ch == "⌘" { return tap(54, .maskCommand, held: 60_000, after: 300_000) }
    if ch == "⌃" { return tap(62, .maskControl, held: 60_000, after: 300_000) }
    if ch == "Ⓙ" { // left ⌘ goes down first, as a finger does it
        modifier(55, .maskCommand, down: true)
        usleep(60_000)
        key(38, .maskCommand)
        modifier(55, .maskCommand, down: false)
        usleep(300_000)
        return
    }
    if ch == "⑤" { key(96, []); usleep(300_000); return }
    if ch == "␢" { key(49, .maskShift); usleep(300_000); return }
    guard let (code, shift) = keyCodes[ch] else { fatalError("no key for \(ch)") }
    key(code, shift ? .maskShift : [])
    // Conversion (Space/Return in Japanese) and word commits take a moment.
    usleep(ch == " " || ch == "⏎" ? 250_000 : 45_000)
}

/// A right modifier pressed and released on its own.
func tap(_ code: CGKeyCode, _ flag: CGEventFlags, held: useconds_t, after: useconds_t) {
    modifier(code, flag, down: true)
    usleep(held)
    modifier(code, flag, down: false)
    usleep(after)
}

func modifier(_ code: CGKeyCode, _ flag: CGEventFlags, down: Bool) {
    let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: code, keyDown: down)!
    e.flags = down ? flag : []
    e.post(tap: .cghidEventTap)
}

func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
        e.flags = flags
        e.post(tap: .cghidEventTap)
        usleep(12_000)
    }
}

let cases = try! String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
    .split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }

// The settings window on its typing tab, a process of its own.
let settings = Process()
settings.executableURL = URL(fileURLWithPath: CommandLine.arguments[2]).appendingPathComponent("Contents/MacOS/Araso")
settings.arguments = ["--settings", "typing"]
try! settings.run()
defer { settings.terminate() }
let window = AXUIElementCreateApplication(settings.processIdentifier)
sleep(2)

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
/// Every element under `element`, depth first. Some element in the window lists the application
/// among its children; following it again recursed until the stack overflowed.
func descendants(_ element: AXUIElement) -> [AXUIElement] {
    let children = (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? [])
        .filter { attribute($0, kAXRoleAttribute) as? String != kAXApplicationRole }
    return children + children.flatMap(descendants)
}
func front() {
    NSRunningApplication(processIdentifier: settings.processIdentifier)?.activate()
    usleep(300_000)
}
/// The typing field's text, read back through Accessibility.
func fieldText() -> String {
    let field = descendants(window).first { attribute($0, kAXRoleAttribute) as? String == kAXTextAreaRole }
    return field.flatMap { attribute($0, kAXValueAttribute) as? String } ?? "<no field>"
}
/// Empties the field: select all, then Delete (with nothing composing, both go to the field).
func clear() {
    key(0, .maskCommand) // ⌘A
    key(51, [])
    usleep(200_000)
}

front()
let probe = CommandLine.arguments.count > 3 ? CommandLine.arguments[3] : "dkssud "
func typingThroughAraso() -> Bool {
    clear()
    for ch in probe { press(ch) }
    usleep(500_000)
    defer { clear() }
    return fieldText() == "안녕 "
}
// Right after an install macOS can take half a minute to hand keys to the new copy: keep trying,
// with the pane's own "Switch to Araso" button (shown while another input source is in use).
var ready = typingThroughAraso()
for _ in 0..<8 where !ready {
    if let button = descendants(window).first(where: {
        attribute($0, kAXRoleAttribute) as? String == kAXButtonRole
            && (attribute($0, kAXTitleAttribute) as? String ?? attribute($0, kAXDescriptionAttribute) as? String ?? "").contains("Araso")
    }) {
        AXUIElementPerformAction(button, kAXPressAction as CFString)
    }
    sleep(5)
    front()
    ready = typingThroughAraso()
}
guard ready else {
    print("Keys don't go through Araso in its settings window (\(probe)didn't become 안녕): pick Araso in the input menu, then run again")
    settings.terminate() // exit skips the defer
    exit(2)
}
var passed = 0
for c in cases where c.count == 2 {
    let (script, expected) = (c[0], c[1].replacingOccurrences(of: "␣", with: " "))
    clear()
    for ch in script { press(ch) }
    usleep(500_000)
    let actual = fieldText()
    let ok = actual == expected
    if ok { passed += 1 }
    print("\(ok ? "PASS" : "FAIL")  \(script)  →  \(actual)\(ok ? "" : "   (expected \(expected))")")
    // Commit anything left composing before the next case, with no terminal waiting.
    setTerminal("🔓")
    press("⏎")
}
let total = cases.filter { $0.count == 2 }.count
print("\(passed)/\(total) passed")
settings.terminate()
exit(passed == total ? 0 : 1)
