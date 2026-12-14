import Foundation

#if canImport(Darwin)
/// A terminal asking for a password (sudo, ssh): one of this user's terminals reads a line with
/// echo off, as a password prompt does (vim and other full-screen programs read raw keys, not
/// lines). Terminals that don't turn on Secure Event Input for it (Orca, Claude's) tell the input
/// method nothing, so the keys go to whichever app has focus as typed, as in a masked field.
/// - The input method can't tell which tty the focused tab is: another tab's prompt passes the
///   keys in every app until it ends (sudo gives up after 5 minutes).
/// - A prompt on the far side of ssh isn't seen: the local tty is raw while ssh runs.
/// - The tty has to be some process's controlling terminal, as a terminal tab's is: a pty only
///   written to (WebDriverAgent's output under xcodebuild, #83) can sit in that mode for hours
///   with nothing reading it.
/// - And one someone types in (`typedIn`): a pty a shell made to talk to a helper, as zsh's
///   `zpty` does for pure's async worker (zsh-async, #135), has echo off and reads lines whenever
///   the worker runs a job, which held every app's keys for as long as `git fetch` took.
public enum PasswordPrompt {
    /// Whether one of `devices` reads a password. A tty that isn't this user's, or isn't open,
    /// doesn't open and doesn't count. About 1–2 ms for 25–40 ttys.
    public static func isWaiting(devices: [String] = terminalDevices()) -> Bool {
        devices.contains { path in
            let fd = open(path, O_RDONLY | O_NOCTTY | O_NONBLOCK)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var t = termios(), st = stat()
            return tcgetattr(fd, &t) == 0 && readsPassword(t.c_lflag)
                && fstat(fd, &st) == 0 && typedIn(st.st_rdev)
        }
    }

    /// Whether the tty `device` is a terminal someone types in: one of its processes (it is some
    /// process's controlling terminal, #83) was started by a process with no terminal of its own,
    /// or its parent is gone (`launchd`'s). A tab's login or shell is (the terminal app or its pty
    /// host started it), and so is a tmux pane (the server has none). A helper on a pty a shell
    /// made (`zpty`, `script`, `expect`) isn't: everything on it was started by that shell, which
    /// has the tab's (a `sudo` run under `script` is missed). Asked only of a tty in a password's
    /// mode, so the process table is read rarely.
    static func typedIn(_ device: dev_t) -> Bool {
        guard let procs = processes(KERN_PROC_TTY, Int32(bitPattern: UInt32(device))) else { return true }
        return procs.contains { process in
            let ppid = process.kp_eproc.e_ppid
            guard ppid > 1, let parents = processes(KERN_PROC_PID, ppid) else { return true }
            return parents.first.map { $0.kp_eproc.e_tdev == -1 } ?? true
        }
    }

    /// The processes `sysctl` lists for `kind` and `value`, or nil where it fails (the table grew
    /// past the estimate's slack), which callers count as a prompt: a prompt missed types it into
    /// a word, a false one only leaves a word undecided.
    static func processes(_ kind: Int32, _ value: Int32) -> [kinfo_proc]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, kind, value]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0 else { return nil }
        guard size > 0 else { return [] }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride + 1)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return nil }
        return Array(procs.prefix(size / MemoryLayout<kinfo_proc>.stride))
    }

    /// A line read with echo off.
    static func readsPassword(_ lflag: tcflag_t) -> Bool {
        lflag & tcflag_t(ICANON) != 0 && lflag & tcflag_t(ECHO) == 0
    }

    /// The pseudo-terminals' devices, `/dev/ttys*`.
    public static func terminalDevices() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? [])
            .filter { $0.hasPrefix("ttys") }.map { "/dev/" + $0 }
    }
}
#endif
