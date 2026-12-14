#if canImport(Darwin)
import Foundation
import Testing
@testable import ArasoCore

/// A terminal waiting for a password gets the keys as typed (`PasswordPrompt`).
@Suite struct PasswordPromptTests {
    /// A session on the tty `path` as a terminal tab's is: its controlling terminal, its process
    /// started by one with no terminal (a terminal app, its pty host), so it counts whether or not
    /// the tests run in a terminal. `/bin/sh` can't start a session for a child, hence perl, as
    /// `scripts/typing-test/typer.swift` does. Killed by the returned function.
    static func controlling(_ path: String) throws -> () -> Void {
        try session(["/usr/bin/perl", "-MPOSIX", "-e", terminal, path, String(getpid())], on: path)
    }

    /// Perl, without a terminal, starts a session that takes the tty (the first argument) as its
    /// controlling terminal and holds it while the process the second names runs.
    static let terminal = """
        my ($tty, $watch) = @ARGV; defined(my $pid = fork) or die;
        if (!$pid) { POSIX::setsid(); open(my $t, "+<", $tty) or die; sleep 1 while kill 0, $watch; exit }
        waitpid($pid, 0)
        """

    /// `args` started in a session of its own, without a terminal, until some process has `path`
    /// as its controlling terminal; the returned function kills every process on `path`, and `args`.
    static func session(_ args: [String], on path: String) throws -> () -> Void {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
        var pid: pid_t = 0
        var argv = args.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        try #require(posix_spawn(&pid, args[0], nil, &attr, &argv, environ) == 0)
        for _ in 0..<200 where (PasswordPrompt.processes(KERN_PROC_TTY, Int32(bitPattern: UInt32(device(path)))) ?? []).isEmpty { usleep(10_000) }
        return {
            killAll(on: path)
            kill(pid, SIGKILL)
            var status: Int32 = 0
            waitpid(pid, &status, 0)
        }
    }

    static func device(_ path: String) -> dev_t {
        var st = stat()
        stat(path, &st)
        return st.st_rdev
    }

    static func killAll(on path: String) {
        for p in PasswordPrompt.processes(KERN_PROC_TTY, Int32(bitPattern: UInt32(device(path)))) ?? [] {
            kill(p.kp_proc.p_pid, SIGKILL)
        }
    }

    /// A pty a shell made for a helper, as zsh's `zpty` does for pure's async worker (#135): echo
    /// off and a line read while the worker runs a job, yet nobody types in it. The shell that
    /// made it has a terminal of its own, where a terminal tab's login has none.
    @Test func ptyAShellMadeIsNotWaiting() throws {
        var master: Int32 = 0, slave: Int32 = 0
        try #require(openpty(&master, &slave, nil, nil, nil) == 0)
        defer { close(master); close(slave) }
        let outer = String(cString: ttyname(slave))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("araso-zpty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = directory.appendingPathComponent("worker.zsh").path
        let reported = directory.appendingPathComponent("tty").path
        // The worker writes down its pty, then runs a job.
        try """
        zmodload zsh/zpty
        zpty -b worker 'zmodload zsh/system; print -r -- /dev/$(ps -o tty= -p $sysparams[pid]) > "$2"; sleep 30'
        sleep 30
        """.write(toFile: script, atomically: true, encoding: .utf8)
        let stop = try Self.session(["/bin/sh", "-c", "exec 3<\"$1\"; exec /bin/zsh -f \"$0\" \"$@\"", script, outer, reported],
                                    on: outer)
        defer { stop() }
        var inner = ""
        for _ in 0..<300 where !inner.hasPrefix("/dev/ttys") {
            usleep(10_000)
            inner = ((try? String(contentsOfFile: reported, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        try #require(inner.hasPrefix("/dev/ttys"))
        defer { Self.killAll(on: inner) }
        let fd = open(inner, O_RDONLY | O_NOCTTY | O_NONBLOCK)
        var t = termios()
        tcgetattr(fd, &t)
        close(fd)
        #expect(PasswordPrompt.readsPassword(t.c_lflag))
        #expect(!(PasswordPrompt.processes(KERN_PROC_TTY, Int32(bitPattern: UInt32(Self.device(inner)))) ?? []).isEmpty)
        #expect(!PasswordPrompt.isWaiting(devices: [inner]))
    }

    /// A line read with echo off (sudo's prompt) is a password; echo on or raw keys (vim) aren't.
    @Test func passwordPromptIsALineReadWithEchoOff() throws {
        var master: Int32 = 0, slave: Int32 = 0
        try #require(openpty(&master, &slave, nil, nil, nil) == 0)
        defer { close(master); close(slave) }
        let path = String(cString: ttyname(slave))
        let stop = try Self.controlling(path)
        defer { stop() }
        var t = termios()
        tcgetattr(slave, &t)
        #expect(!PasswordPrompt.isWaiting(devices: [path]))
        t.c_lflag &= ~tcflag_t(ECHO)
        tcsetattr(slave, TCSANOW, &t)
        #expect(PasswordPrompt.isWaiting(devices: [path]))
        t.c_lflag &= ~tcflag_t(ICANON)
        tcsetattr(slave, TCSANOW, &t)
        #expect(!PasswordPrompt.isWaiting(devices: [path]))
    }

    /// A pty in a password's mode that no process has as its controlling terminal (WebDriverAgent's
    /// output under xcodebuild, #83) isn't a prompt; once a session takes it, it is.
    @Test func ttyNoProcessControlsIsNotWaiting() throws {
        var master: Int32 = 0, slave: Int32 = 0
        try #require(openpty(&master, &slave, nil, nil, nil) == 0)
        defer { close(master); close(slave) }
        let path = String(cString: ttyname(slave))
        var t = termios()
        tcgetattr(slave, &t)
        t.c_lflag &= ~tcflag_t(ECHO)
        tcsetattr(slave, TCSANOW, &t)
        #expect(!PasswordPrompt.isWaiting(devices: [path]))
        let stop = try Self.controlling(path)
        defer { stop() }
        #expect(PasswordPrompt.isWaiting(devices: [path]))
    }

    /// A tty that is gone, or a path that isn't one, doesn't count.
    @Test func missingDeviceIsNotWaiting() {
        #expect(!PasswordPrompt.isWaiting(devices: ["/dev/ttys-araso-missing", "/dev/null"]))
    }

    /// Without devices given, the user's pseudo-terminals are read: a new one is among them, and
    /// its prompt is seen. (Not the other way round: a real terminal may be asking meanwhile.)
    @Test func defaultDevicesSeeANewPseudoTerminal() throws {
        var master: Int32 = 0, slave: Int32 = 0
        try #require(openpty(&master, &slave, nil, nil, nil) == 0)
        defer { close(master); close(slave) }
        let devices = PasswordPrompt.terminalDevices()
        #expect(devices.contains(String(cString: ttyname(slave))))
        #expect(devices.allSatisfy { $0.hasPrefix("/dev/ttys") })
        let stop = try Self.controlling(String(cString: ttyname(slave)))
        defer { stop() }
        var t = termios()
        tcgetattr(slave, &t)
        t.c_lflag &= ~tcflag_t(ECHO)
        tcsetattr(slave, TCSANOW, &t)
        #expect(PasswordPrompt.isWaiting())
    }
}
#endif
