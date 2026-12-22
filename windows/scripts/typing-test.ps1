# Real typing through the installed input method (scripts/typing-test on macOS): installs
# Araso-Setup.exe silently, makes Araso the input method for new windows, opens Notepad, sends key
# events (scan codes, as a keyboard does) and reads Notepad's text back.
#   pwsh windows/scripts/typing-test.ps1 build/Araso-Setup.exe
# Takes over the keyboard and the focus: run it on a machine nobody is using (the CI's).
param([string]$Installer = "build/Araso-Setup.exe")
$ErrorActionPreference = "Stop"
# The text service and the host log here too (machine-wide, so Notepad and the host both see it).
$log = Join-Path $env:TEMP "araso.log"
[Environment]::SetEnvironmentVariable("ARASO_LOG", $log, "Machine")
[Environment]::SetEnvironmentVariable("ARASO_LOG", $log, "User")
$env:ARASO_LOG = $log

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class Keys {
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk, wScan; public uint dwFlags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Explicit, Size = 40)] struct INPUT { [FieldOffset(0)] public uint type; [FieldOffset(8)] public KEYBDINPUT ki; }
    [DllImport("user32.dll")] static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out RECT rect);
    [DllImport("user32.dll")] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, StringBuilder l);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool WaitNamedPipe(string name, uint timeout);
    [DllImport("input.dll", CharSet = CharSet.Unicode)] public static extern bool InstallLayoutOrTip(string profile, uint flags);
    [DllImport("input.dll", CharSet = CharSet.Unicode)] public static extern bool SetDefaultLayoutOrTip(string profile, uint flags);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr process);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    public static string Title(IntPtr window) { var text = new StringBuilder(256); GetWindowText(window, text, 256); return text.ToString(); }
    [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint thread);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    /// The field a case types into, and the first other window seen in front of it: looked at as
    /// each key goes out, since a window may come forward, take a key and go between two looks.
    public static IntPtr Field = IntPtr.Zero;
    public static bool Strayed = false;
    public static uint StrayProcess = 0;
    public static string StrayTitle = "";
    public static void Watch(IntPtr field) { Field = field; Strayed = false; StrayProcess = 0; StrayTitle = ""; }
    public static void Look() {
        if (Field == IntPtr.Zero || Strayed) return;
        IntPtr front = GetForegroundWindow();
        if (front == IntPtr.Zero || front == Field) return;
        Strayed = true;
        GetWindowThreadProcessId(front, out StrayProcess);
        StrayTitle = Title(front);
    }
    const uint SCANCODE = 0x8, KEYUP = 0x2, EXTENDED = 0x1;
    public static void Key(ushort scan, bool up, bool extended) {
        Look();
        var input = new INPUT[1];
        input[0].type = 1;
        input[0].ki.wScan = scan;
        input[0].ki.dwFlags = SCANCODE | (up ? KEYUP : 0) | (extended ? EXTENDED : 0);
        SendInput(1, input, Marshal.SizeOf(typeof(INPUT)));
    }
    /// A key by its virtual-key code, as a Korean keyboard's 한/영 and 한자 keys arrive.
    public static void Virtual(ushort vk, bool up) {
        Look();
        var input = new INPUT[1];
        input[0].type = 1;
        input[0].ki.wVk = vk;
        input[0].ki.dwFlags = up ? KEYUP : 0;
        SendInput(1, input, Marshal.SizeOf(typeof(INPUT)));
    }
    delegate bool EnumProc(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc proc, IntPtr data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr window, StringBuilder name, int size);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr window, int index);
    /// The first multi-line Edit control in a window (Try Typing's field in the settings window).
    public static IntPtr FindMultilineEdit(IntPtr parent) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(parent, (window, data) => {
            var name = new StringBuilder(32);
            GetClassName(window, name, 32);
            if (name.ToString() == "Edit" && (GetWindowLong(window, -16) & 0x4) != 0) { found = window; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    [DllImport("user32.dll")] static extern IntPtr GetParent(IntPtr window);
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr control);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageW")] static extern IntPtr SendText(IntPtr window, uint message, IntPtr w, string l);
    /// The first control of a class in a window, with one of these titles when any are given.
    public static IntPtr Control(IntPtr parent, string cls, string[] titles) {
        IntPtr found = IntPtr.Zero;
        EnumChildWindows(parent, (window, data) => {
            var name = new StringBuilder(32);
            GetClassName(window, name, 32);
            if (name.ToString() != cls) return true;
            if (titles.Length > 0 && Array.IndexOf(titles, Text(window)) < 0) return true;
            found = window;
            return false;
        }, IntPtr.Zero);
        return found;
    }
    /// Araso's own dialog open in the settings window's process.
    public static IntPtr Dialog() { return FindWindow("ArasoDialog", null); }
    public static void SetText(IntPtr control, string text) { SendText(control, 0x0C /* WM_SETTEXT */, IntPtr.Zero, text); }
    /// What a click on a button tells its window. Posted: a button may open a dialog and wait on it.
    public static void Click(IntPtr button) {
        PostMessage(GetParent(button), 0x111 /* WM_COMMAND, BN_CLICKED */, (IntPtr)GetDlgCtrlID(button), button);
    }
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint from, uint to, bool attach);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr window);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    /// Gives a control in another app the keyboard focus, as a click in it would.
    public static void Focus(IntPtr control) {
        uint thread = GetWindowThreadProcessId(control, IntPtr.Zero);
        AttachThreadInput(GetCurrentThreadId(), thread, true);
        SetFocus(control);
        AttachThreadInput(GetCurrentThreadId(), thread, false);
    }
    /// Brings a window to the front even when Windows' foreground lock would refuse: as the
    /// window in front's own thread asks it.
    public static bool Front(IntPtr window) {
        IntPtr front = GetForegroundWindow();
        uint thread = front == IntPtr.Zero ? 0 : GetWindowThreadProcessId(front, IntPtr.Zero);
        uint own = GetCurrentThreadId();
        if (thread != 0 && thread != own) AttachThreadInput(own, thread, true);
        bool done = SetForegroundWindow(window);
        if (thread != 0 && thread != own) AttachThreadInput(own, thread, false);
        return done;
    }
    [StructLayout(LayoutKind.Sequential)] struct COPYDATASTRUCT { public IntPtr dwData; public int cbData; public IntPtr lpData; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr w, ref COPYDATASTRUCT l, uint flags, uint timeout, out IntPtr result);
    /// Has the host read its files again, as the settings window does after a change (kCopyReload).
    public static bool Reload() {
        IntPtr host = FindWindow("ArasoHostWindow", null);
        if (host == IntPtr.Zero) return false;
        IntPtr data = Marshal.AllocHGlobal(1);
        try {
            var copy = new COPYDATASTRUCT { dwData = (IntPtr)1, cbData = 0, lpData = data };
            IntPtr result;
            return SendMessageTimeout(host, 0x4A /* WM_COPYDATA */, IntPtr.Zero, ref copy, 0x2 /* SMTO_ABORTIFHUNG */, 2000, out result) != IntPtr.Zero;
        } finally { Marshal.FreeHGlobal(data); }
    }
    public static string Text(IntPtr edit) {
        int length = (int)SendMessage(edit, 0x0E /* WM_GETTEXTLENGTH */, IntPtr.Zero, IntPtr.Zero);
        var text = new StringBuilder(length + 1);
        SendMessage(edit, 0x0D /* WM_GETTEXT */, (IntPtr)(length + 1), text);
        return text.ToString();
    }
}
"@

$script:language = "0412"
$tip = "0412:{6D6C7D5F-3B7F-4F0E-9A2C-417261736F01}{6D6C7D5F-3B7F-4F0E-9A2C-417261736F02}"
# Only the installer is waited for: -Wait would also wait for the host it starts, which stays.
# (Not $installer: PowerShell's names ignore case, and the [string] parameter would take the process.)
$setup = Start-Process -FilePath $Installer -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -PassThru
$setup.WaitForExit()
if ($setup.ExitCode -ne 0) { throw "install failed ($($setup.ExitCode))" }
Write-Host "installed"
$folder = "$env:ProgramFiles\Araso"
if (-not (Test-Path "$folder\ArasoTip.dll")) { throw "not installed in $folder" }
[Keys]::InstallLayoutOrTip($tip, 0) | Out-Null
if (-not [Keys]::SetDefaultLayoutOrTip($tip, 0)) { Write-Host "SetDefaultLayoutOrTip failed" }
# A new window starts in the default input method only when it overrides the language list's first.
Set-WinDefaultInputMethodOverride -InputTip $tip
# The host warms its models up before it opens its pipe (\\.\pipe\Araso.<session>.<user>, as
# PipeName() in Common.cpp names it): wait for the pipe, not a fixed time. A host started while
# another is still exiting (the installer's, just killed) finds the single-instance mutex taken and
# quits at once, leaving none: wait for the old one to go, and start it again if it quit.
# Only this session's host counts: the mutex and the pipe are per session, as a host is.
function Get-SessionHost { Get-Process ArasoHost -ErrorAction SilentlyContinue | Where-Object SessionId -eq $script:session }
function Start-Host {
    $script:session = (Get-Process -Id $PID).SessionId
    Get-SessionHost | Stop-Process -Force -ErrorAction SilentlyContinue
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-SessionHost) -and $clock.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 100 }
    $pipe = "\\.\pipe\Araso.$script:session.$env:USERNAME"
    $starts = 0
    $clock.Restart()
    # WaitNamedPipe doesn't connect. It fails with ERROR_FILE_NOT_FOUND (2) while there's no pipe and
    # ERROR_SEM_TIMEOUT (121) while every instance is busy; anything else is no host to type through.
    while (-not [Keys]::WaitNamedPipe($pipe, 1)) {
        $code = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        if ($code -ne 2 -and $code -ne 121) { throw "host: waiting for its pipe failed ($code)" }
        if ($clock.Elapsed.TotalSeconds -ge 60) { throw "host: no pipe after 60 s ($starts starts)" }
        if (-not (Get-SessionHost)) {
            Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--server"
            $starts++
        }
        Start-Sleep -Milliseconds 250
    }
    Write-Host "host: pipe open after $([Math]::Round($clock.Elapsed.TotalSeconds, 1)) s ($starts starts)"
}
# A host started by the installer doesn't have ARASO_LOG: start it afresh.
Start-Host

# The text service created as TSF creates it, in an x64 process (ArasoHost.exe) and in one of this
# machine's own (PowerShell): on ARM64 Windows the forwarder must hand each its own build.
$created = @()
Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--load-text-service" -Wait
$x64 = (Get-Content $log -ErrorAction SilentlyContinue | Select-String "text service:" | Select-Object -Last 1) -as [string]
Write-Host "x64 process: $x64"
$created += $x64 -match "created"
try {
    $service = [Activator]::CreateInstance([Type]::GetTypeFromCLSID([Guid]"6D6C7D5F-3B7F-4F0E-9A2C-417261736F01"))
    $own = (Get-Process -Id $PID).Modules | Where-Object { $_.ModuleName -like "ArasoTip*.dll" } | ForEach-Object FileName
    Write-Host "text service in this $([Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture) process: created, $($own -join ', ')"
    [Runtime.InteropServices.Marshal]::ReleaseComObject($service) | Out-Null
    $created += $true
} catch {
    Write-Host "text service in this process: FAILED ($($_.Exception.Message))"
    $created += $false
}
if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
    $x64ok = $x64 -match "ArasoTipX64.dll"
    $ownok = ($own -join ",") -match "ArasoTipArm64.dll"
    $created += $x64ok, $ownok
}

# A Store app (AppContainer) reaching the host: the pipe's security lets such apps in.
$container = Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--appcontainer-test" -Wait -PassThru
Write-Host "AppContainer: $(if ($container.ExitCode -eq 0) { 'attached to the host' } else { "FAILED ($($container.ExitCode))" })"
$created += $container.ExitCode -eq 0
# A low-integrity app: it must see that the host is what serves the pipe.
$low = Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--low-integrity-test" -Wait -PassThru
Write-Host "low integrity: $(if ($low.ExitCode -eq 0) { 'attached to the host' } else { "FAILED ($($low.ExitCode))" })"
$created += $low.ExitCode -eq 0

# Letters' scan codes on a US keyboard.
$scans = @{}
$rows = @(@("1234567890-", 0x02), @("qwertyuiop", 0x10), @("asdfghjkl", 0x1E), @("zxcvbnm", 0x2C))
foreach ($row in $rows) { for ($i = 0; $i -lt $row[0].Length; $i++) { $scans[[string]$row[0][$i]] = $row[1] + $i } }
$scans[" "] = 0x39
# Typed with left Shift (0x2A) held.
$shifted = @{ "_" = 0x0C }

function Send-Keys([string]$keys) {
    foreach ($ch in $keys.ToCharArray()) {
        $shift = $shifted.ContainsKey([string]$ch)
        $scan = if ($shift) { $shifted[[string]$ch] } else { $scans[[string]$ch] }
        if ($shift) { [Keys]::Key(0x2A, $false, $false); Start-Sleep -Milliseconds 20 }
        [Keys]::Key($scan, $false, $false); Start-Sleep -Milliseconds 40
        [Keys]::Key($scan, $true, $false); Start-Sleep -Milliseconds 40
        if ($shift) { [Keys]::Key(0x2A, $true, $false); Start-Sleep -Milliseconds 20 }
    }
}

# A field to type into: Notepad (its Edit control, through IMM32's compatibility layer) or a WPF
# TextBox (TSF's own). Answers what reads its text back.
function Open-Field([string]$kind) {
    if ($kind -eq "host") {
        # Try Typing in Araso's settings window: an x64 app (under emulation on ARM64 Windows).
        $process = Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--settings", "typing" -PassThru
        for ($i = 0; $i -lt 60 -and $process.MainWindowHandle -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 250; $process.Refresh() }
        Start-Sleep -Seconds 2
        $edit = [Keys]::FindMultilineEdit($process.MainWindowHandle)
        if ($edit -eq [IntPtr]::Zero) { Write-Host "host: no Try Typing field" }
        [Keys]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
        Start-Sleep -Milliseconds 300
        [Keys]::Focus($edit)
        Start-Sleep -Seconds 1
        return @{ process = $process; window = $process.MainWindowHandle; read = { [Keys]::Text($edit) }.GetNewClosure() }
    }
    if ($kind -ne "notepad") {
        $out = Join-Path $env:TEMP "araso-field.txt"
        Remove-Item $out -ErrorAction SilentlyContinue
        # No console: where Windows Terminal is the default terminal (CI's ARM64 runner) a console is
        # a terminal window, which came forward over the field and stayed when the field closed.
        $start = New-Object Diagnostics.ProcessStartInfo "powershell"
        $start.Arguments = "-STA -NoProfile -File `"$PSScriptRoot\field.ps1`" $kind `"$out`""
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($start)
        for ($i = 0; $i -lt 60 -and $process.MainWindowHandle -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 250; $process.Refresh() }
        Start-Sleep -Seconds 2 # the window draws, then focuses the box
        # The field rewrites the file as its text changes, also while Case reads it again: shared,
        # so that write never fails, and a read that meets one is read as nothing yet.
        $read = {
            try {
                $stream = [IO.File]::Open($out, "Open", "Read", "ReadWrite, Delete")
                try { (New-Object IO.StreamReader $stream, ([Text.Encoding]::UTF8)).ReadToEnd() } finally { $stream.Dispose() }
            } catch [IO.IOException] { "" }
        }
        return @{ process = $process; window = $process.MainWindowHandle; read = $read.GetNewClosure() }
    }
    $process = Start-Process notepad -PassThru
    Start-Sleep -Seconds 3
    $window = $process.MainWindowHandle
    $edit = [Keys]::FindWindowEx($window, [IntPtr]::Zero, "Edit", $null)
    $class = "Edit"
    if ($edit -eq [IntPtr]::Zero) { $edit = [Keys]::FindWindowEx($window, [IntPtr]::Zero, "RichEditD2DPT", $null); $class = "RichEditD2DPT" }
    Write-Host "notepad's field: $class"
    return @{ process = $process; window = $window; read = { [Keys]::Text($edit) }.GetNewClosure() }
}

# Brings a field's window to the front in Korean (Araso's language) and says how it stands.
function Ready($field, [string]$kind) {
    $window = $field.window
    Clear-FirstSignIn
    for ($i = 0; $i -lt 10 -and [Keys]::GetForegroundWindow() -ne $window; $i++) {
        [Keys]::Front($window) | Out-Null
        Start-Sleep -Milliseconds 300
    }
    if ([Keys]::GetForegroundWindow() -ne $window) {
        Clear-FirstSignIn
        for ($i = 0; $i -lt 5 -and [Keys]::GetForegroundWindow() -ne $window; $i++) {
            [Keys]::Front($window) | Out-Null
            Start-Sleep -Milliseconds 300
        }
    }
    Start-Sleep -Milliseconds 500
    $thread = [Keys]::GetWindowThreadProcessId($window, [IntPtr]::Zero)
    $layout = "{0:X8}" -f [Keys]::GetKeyboardLayout($thread).ToInt64()
    for ($i = 0; $i -lt 10 -and -not $layout.EndsWith($script:language); $i++) {
        [Keys]::Front($window) | Out-Null
        # As the taskbar's indicator does: ask the window to switch to the language Araso is listed under.
        $hkl = [IntPtr][Convert]::ToInt64($script:language + $script:language, 16)
        [Keys]::PostMessage($window, 0x50 <# WM_INPUTLANGCHANGEREQUEST #>, [IntPtr]::Zero, $hkl) | Out-Null
        Start-Sleep -Milliseconds 800
        $layout = "{0:X8}" -f [Keys]::GetKeyboardLayout($thread).ToInt64()
    }
    $front = [Keys]::GetForegroundWindow() -eq $window
    $loaded = (Get-Process -Id $field.process.Id -ErrorAction SilentlyContinue).Modules | Where-Object { $_.ModuleName -eq "ArasoTip.dll" } | Select-Object -First 1
    if (-not $front) { Write-Host "${kind}: $(Front-Window) is in front" }
    Write-Host "${kind}: in front $front, layout $layout, ArasoTip.dll $(if ($loaded) { $loaded.FileName } else { 'not loaded' })"
    return $front
}

# Every case starts with nothing learned. A switch is a correction, and the cases switch hello
# again and again: two were learned, after which hello went in as ㅗ디ㅣㅐ and the next case's
# switch (한/영 on the word just committed, right Alt) took it back to hello, as it should. Which
# switches were learned depended on the order of the cases and on whether a key came after the
# switch before the field closed, so cases failed on one runner and not the other: 한/영 while
# typing in Notepad on x64 every time (PR #88, cd0aa06), though the text service kept the key and
# the host switched the word each time (aimdevlee/windows-hangul-classic-debug's log).
function Forget-Learned {
    Remove-Item (Join-Path $env:APPDATA "Araso\dictionary.json") -ErrorAction SilentlyContinue
    if (-not [Keys]::Reload()) { Write-Host "host: no window to reload" }
}

# CI's ARM64 runner, fresh from its first sign-in, still opens windows of its own over the field now
# and then (WSL's first run, again after it was closed), and on both runners the host may answer the
# first key of Try Typing late, which loses it ('kssud hello ', "host didn't answer (995)": ARM since
# 2026-11-03, x64 on 2026-11-04): a case that comes out wrong is typed once more, in a new field, and
# has to come out right then. Every try starts with nothing learned, so a retry teaches nothing.
# A field that never came to the front gets no keys: they would go to whatever is in front (the
# runner's agent console, 2026-11-03) and the case read as Araso typing nothing. Such a try is
# typed again, up to twice, on either runner, and a case that never got the front is the runner's.
# A try that comes out wrong shows the log written during it: the log's end alone, printed once at
# the end, had long lost an early case's lines.
# What comes after the keys (a switch key, a hold) waits until their words are in the field, as a
# person sees a word before switching it. While WSL's terminal starts, the ARM64 runner's field took
# the keys late and all at once, the hold with them: right Alt held 650 ms went down and up 16 ms
# apart to the text service, and 469 ms on another run (v0.6.4's tag, 2026-12-04), a tap either way,
# since a hold is timed as its events are handled. The tap listed the readings and the 1 picked
# clekkr. A try that comes out wrong with another window in front at any key of it (that terminal
# came forward 190 ms into the hold, and took the 1) is the runner's too: typed again, as one that
# never got the front is. At any key ([Keys]::Look), not only once they are all sent: a window that
# took a key and went away again would be in nobody's way by then.
$script:unfocused = @()
function Log-Length { if (Test-Path $log) { @(Get-Content $log).Count } else { 0 } }
function Await-Words($field, [string]$keys, [string]$kind) {
    if (-not $keys.EndsWith(" ")) { return }
    $words = $keys.Split(" ").Count - 1
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (([string](& $field.read)).Split(" ").Count - 1 -lt $words) {
        if ($clock.Elapsed.TotalSeconds -ge 3) { Write-Host "${kind}: the words aren't in the field after 3 s"; return }
        Start-Sleep -Milliseconds 50
        [Keys]::Look()
    }
    if ($clock.ElapsedMilliseconds -ge 300) { Write-Host "${kind}: the words were in the field after $($clock.ElapsedMilliseconds) ms" }
}
function Case([string]$keys, [string]$expected, [scriptblock]$after, [string]$kind = "notepad") {
    $attempts = 2
    $unready = 0
    for ($attempt = 1; ; $attempt++) {
        Forget-Learned
        $mark = Log-Length
        $field = Open-Field $kind
        $window = $field.window
        if (-not (Ready $field $kind)) {
            Stop-Process -Id $field.process.Id -Force
            Write-Host "$kind typed '$keys': not sent, the field never came to the front"
            if (++$unready -le 2) { $attempt--; continue }
            $script:unfocused += "$kind '$keys'"
            return $false
        }
        [Keys]::Watch($window)
        Send-Keys $keys
        if ($after) { Await-Words $field $keys $kind; & $after }
        Start-Sleep -Milliseconds 800
        [Keys]::Look()
        $lost = [Keys]::Strayed
        if ($lost) {
            $stray = "$((Get-Process -Id ([Keys]::StrayProcess) -ErrorAction SilentlyContinue).ProcessName) '$([Keys]::StrayTitle)'"
            $still = if ([Keys]::GetForegroundWindow() -ne $window) { ", $(Front-Window) is now" } else { ", the field is again" }
            Write-Host "${kind}: $stray was in front while it was typed$still"
        }
        [Keys]::Watch([IntPtr]::Zero)
        # Read again for a moment while it differs: a read that met the field's write is read as nothing.
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (($text = & $field.read) -ne $expected -and $clock.Elapsed.TotalSeconds -lt 3) { Start-Sleep -Milliseconds 100 }
        Stop-Process -Id $field.process.Id -Force
        Write-Host "$kind typed '$keys' → '$text'"
        if ($text -ne $expected -and (Test-Path $log)) {
            Write-Host "--- araso.log while it was typed"
            Get-Content $log | Select-Object -Skip $mark | Select-String -NotMatch "scan code" | Select-Object -First 200 | Out-Host
            Write-Host "---"
        }
        if ($text -ne $expected -and $lost -and ++$unready -le 2) {
            Write-Host "${kind}: again, the field lost the front while it was typed"
            $attempt--; continue
        }
        if ($text -eq $expected -or $attempt -ge $attempts) { return $text -eq $expected }
        Write-Host "${kind}: again"
    }
}

# Switching the word just committed comes after a person's pause (300 ms here): in a classic app the
# word and its space reach the Edit control through posted messages, a moment after they go in, and
# a switch before that finds the text before the caret not yet the word.
function Press-Virtual([int]$vk) {
    [Keys]::Virtual($vk, $false); Start-Sleep -Milliseconds 60
    [Keys]::Virtual($vk, $true); Start-Sleep -Milliseconds 200
}

function Tap([int]$scan) {
    [Keys]::Key($scan, $false, $true); Start-Sleep -Milliseconds 60
    [Keys]::Key($scan, $true, $true); Start-Sleep -Milliseconds 200
}

# Held past the tap's half second, as a keyboard does it: the key repeating until it goes up.
function Hold([int]$scan, [int]$milliseconds = 650) {
    [Keys]::Key($scan, $false, $true)
    for ($held = 0; $held -lt $milliseconds; $held += 50) {
        Start-Sleep -Milliseconds 50
        if ($held -ge 300) { [Keys]::Key($scan, $false, $true) } else { [Keys]::Look() }
    }
    [Keys]::Key($scan, $true, $true); Start-Sleep -Milliseconds 400
}

# The classic field: Notepad's Edit control (Windows 10, Server), or the same control in a WinForms
# window where Notepad is Windows 11's own app (CI's ARM64 runner).
$classic = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "winforms" } else { "notepad" }

# The window in front: its process and title.
function Front-Window {
    $window = [Keys]::GetForegroundWindow()
    $id = [uint32]0
    [Keys]::GetWindowThreadProcessId($window, [ref]$id) | Out-Null
    "$((Get-Process -Id $id -ErrorAction SilentlyContinue).ProcessName) '$([Keys]::Title($window))'"
}

# CI's ARM64 runner comes up with its first sign-in still on screen, and what is in front keeps
# every other window from coming forward: no key reached any field until a case's Return happened to
# go through it. The privacy screen ("Choose privacy settings for your device", WWAHost's "Microsoft
# account") takes Return through its pages (Next, then Accept); the search flyout and widgets after it, Esc.
# On ARM64, WSL's first run comes up in Windows Terminal a little later, and again after it was
# closed (titled wsl.exe, then Terminal), and takes the focus: that Windows Terminal is closed. Only
# by those titles: the runner's own agent may be in a Windows Terminal too (x64), and goes with it.
function Clear-FirstSignIn {
    $wsl = @()
    if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
        $wsl = @(Get-Process WindowsTerminal -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq "Terminal" -or $_.MainWindowTitle -like "*wsl.exe" })
    }
    if ($wsl) {
        Write-Host "the first sign-in's WSL terminal is open ($(($wsl | ForEach-Object MainWindowTitle) -join ', ')): closed"
        $wsl | Stop-Process -Force -ErrorAction SilentlyContinue
        Get-Process wsl -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    for ($i = 0; ; $i++) {
        $front = Front-Window
        if ($front -eq "WWAHost 'Microsoft account'") { $scan = 0x1C }
        elseif ($front -match "^(SearchHost|StartMenuExperienceHost|Widgets) ") { $scan = 0x01 }
        else { return }
        if ($i -eq 8) { throw "the first sign-in's $front stays in front after 8 keys" }
        Write-Host "the first sign-in's $front is in front: $(if ($scan -eq 0x1C) { 'Return' } else { 'Esc' })"
        [Keys]::Key($scan, $false, $false); Start-Sleep -Milliseconds 60; [Keys]::Key($scan, $true, $false)
        Start-Sleep -Seconds 2
    }
}
Clear-FirstSignIn
Write-Host "in front before the cases: $(Front-Window)"

# The first WPF window of a fresh machine loads .NET's WPF for a while and may come up behind:
# one opened and closed first.
$warm = Open-Field "wpf"
Start-Sleep -Seconds 2
# Brought forward in Korean too: the first window to load the text service after the first sign-in
# (CI's ARM64 runner) stayed in English through every language request.
Ready $warm "warm-up wpf" | Out-Null
Stop-Process -Id $warm.process.Id -Force

$results = @(
    # A WPF TextBox: a TSF text store, where the word is composed in the text.
    (Case "dkssud hello " "안녕 hello " $null "wpf"),
    # Right Alt tapped alone switches the word just committed (0x38 extended: right Alt).
    (Case "hello " "ㅗ디ㅣㅐ " { Tap 0x38 } "wpf"),
    # A word earlier in the line: ← five times into 하세요, right Alt, → over 감사, Return, then the
    # caret is back at the line's end (← 0x4B, → 0x4D extended; Return 0x1C).
    (Case "dkssud gktpdy rkatk " "안녕 gktpdy rkatk hello " {
        1..5 | ForEach-Object { Tap 0x4B }
        Tap 0x38; Tap 0x4D
        [Keys]::Key(0x1C, $false, $false); Start-Sleep -Milliseconds 60; [Keys]::Key(0x1C, $true, $false); Start-Sleep -Milliseconds 200
        Send-Keys "hello "
    } "wpf"),
    # Try Typing in the settings window: an x64 app, also on ARM64 Windows.
    (Case "dkssud hello " "안녕 hello " $null "host"),
    # A classic app's Edit control, where the word is drawn at the caret and goes in whole.
    (Case "dkssud hello " "안녕 hello " $null $classic),
    (Case "gksrmf " "한글 " $null $classic),
    # Digits and _ inside a word: code names as typed, Korean words in Korean, a particle split off,
    # and a word shown as Korean switched whole.
    (Case "cmd0 en_s2c src_dir dhqtus1 qhrhtj_chlwhd wp1wkd mp3fmf " "cmd0 en_s2c src_dir 옵션1 보고서_최종 제1장 mp3를 " $null "wpf"),
    (Case "dkssud-1" "dkssud-1 " { Tap 0x38; Send-Keys " " } "wpf"),
    # Switched while typing, before the Space.
    (Case "hello" "ㅗ디ㅣㅐ " { Tap 0x38; Send-Keys " " } $classic),
    # Right Ctrl tapped alone pauses (0x1D extended): keys then go in as typed.
    (Case "" "dkssud " { Tap 0x1D; Send-Keys "dkssud " } $classic),
    # Right Alt held: the guesses for the word just committed, the first shown, a digit picks it;
    # Esc puts the word back. Longer than the text service's one second for a repeated press too.
    (Case "clekkr " "치다가 " { Hold 0x38; Send-Keys "1" } "wpf"),
    (Case "clekkr " "치다가 " { Hold 0x38 1400; Send-Keys "1" } "wpf"),
    (Case "clekkr " "clekkr " { Hold 0x38; [Keys]::Key(0x01, $false, $false); Start-Sleep -Milliseconds 60; [Keys]::Key(0x01, $true, $false); Start-Sleep -Milliseconds 300 } "wpf"),
    # Held with nothing to guess at: nothing happens, and typing goes on.
    (Case "" "hello " { Hold 0x38; Send-Keys "hello " } "wpf"),
    # A Korean keyboard's 한/영 (VK_HANGUL) switches; 한자 (VK_HANJA) pauses.
    (Case "hello" "ㅗ디ㅣㅐ " { Press-Virtual 0x15; Send-Keys " " } $classic),
    (Case "" "dkssud " { Press-Virtual 0x19; Send-Keys "dkssud " } $classic)
)
# Korean off (#139), everywhere and in one app (apps.json: powershell.exe, the WPF field's process),
# each with something only a running Araso types: the same keys untouched by it would pass too.
# `Case` has the host read the files again before it opens its field, as the settings window does.
function Set-Files([string]$settings, [string]$apps) {
    $support = Join-Path $env:APPDATA "Araso"
    New-Item -ItemType Directory -Force $support | Out-Null
    [IO.File]::WriteAllText((Join-Path $support "settings.json"), $settings)
    [IO.File]::WriteAllText((Join-Path $support "apps.json"), $apps)
}
function Press-Return {
    [Keys]::Key(0x1C, $false, $false); Start-Sleep -Milliseconds 60
    [Keys]::Key(0x1C, $true, $false); Start-Sleep -Milliseconds 200
}
Write-Host "Korean off"
Set-Files '{ "japanese": true, "korean": false }' '{}'
$results += Case "dkssud githubdp hello " "dkssud githubdp hello " $null "wpf"
$results += Case "githubde" "githubで" { Press-Return } "wpf"
$results += Case "dkssud hello " "dkssud hello " $null $classic
# With Japanese off too, the switch key has only English to give.
Set-Files '{ "korean": false }' '{}'
$results += Case "hello" "hello " { Tap 0x38; Send-Keys " " } "wpf"
Write-Host "Korean off, on in the WPF field's app"
Set-Files '{ "korean": false }' '{ "powershell.exe": { "korean": true } }'
$results += Case "dkssud githubdp " "안녕 github에 " $null "wpf"
Write-Host "Korean on, off in the WPF field's app"
Set-Files '{}' '{ "powershell.exe": { "korean": false } }'
$results += Case "dkssud githubdp " "dkssud githubdp " $null "wpf"
$results += Case "dkssud hello " "안녕 hello " $null "host"
Write-Host "Korean on again"
"settings.json", "apps.json" | ForEach-Object { Remove-Item (Join-Path $env:APPDATA "Araso\$_") -ErrorAction SilentlyContinue }
$results += Case "dkssud githubdp " "안녕 github에 " $null "wpf"
# Which key right Alt is here decides how a hold gets to the host (`IsRightAltHangul`).
Write-Host "right Alt as VK_HANGUL: $(@(Select-String -Path $log -SimpleMatch 'right Alt arrives as VK_HANGUL' -ErrorAction SilentlyContinue).Count) presses"
# Reported, not required: switching the word just committed in a classic app, whose text Araso
# edits only through Windows' compatibility layer. With nothing learned the word stays as it went in,
# by right Alt and 한/영 alike, on both CI runners; 한/영's case passed while it was required only
# because hello had been learned as ㅗ디ㅣㅐ by then, so the switch had nothing to do.
Case "hello " "ㅗ디ㅣㅐ " { Start-Sleep -Milliseconds 300; Tap 0x38 } $classic | Out-Null
Case "hello " "ㅗ디ㅣㅐ " { Start-Sleep -Milliseconds 300; Press-Virtual 0x15 } $classic | Out-Null
# Reported, not required: a Korean 103-key keyboard's own scan codes for 한/영 (0xF2) and 한자
# (0xF1), which Windows turns into VK_HANGUL and VK_HANJA only with that keyboard type set.
Case "hello " "ㅗ디ㅣㅐ " { [Keys]::Key(0xF2, $false, $false); Start-Sleep -Milliseconds 200 } $classic | Out-Null
Case "" "dkssud " { [Keys]::Key(0xF1, $false, $false); Start-Sleep -Milliseconds 200; Send-Keys "dkssud " } $classic | Out-Null

# The settings window's add dialogs: what is filled in must reach the file.
function Add-In-Settings([string]$tab, [string[]]$button, [string]$text, [string]$file) {
    $path = Join-Path $env:APPDATA "Araso\$file"
    Remove-Item $path -ErrorAction SilentlyContinue
    $process = Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--settings", $tab -PassThru
    try {
        $open = $ok = [IntPtr]::Zero
        for ($i = 0; $i -lt 60 -and $open -eq [IntPtr]::Zero; $i++) {
            Start-Sleep -Milliseconds 250
            $process.Refresh()
            if ($process.MainWindowHandle -ne [IntPtr]::Zero) { $open = [Keys]::Control($process.MainWindowHandle, "Button", $button) }
        }
        if ($open -eq [IntPtr]::Zero) { Write-Host "add in ${tab}: FAILED (no button)"; return $false }
        [Keys]::Click($open)
        for ($i = 0; $i -lt 40 -and $ok -eq [IntPtr]::Zero; $i++) {
            Start-Sleep -Milliseconds 250
            $dialog = [Keys]::Dialog()
            if ($dialog -ne [IntPtr]::Zero) { $ok = [Keys]::Control($dialog, "Button", @("Add", "추가")) }
        }
        if ($ok -eq [IntPtr]::Zero) { Write-Host "add in ${tab}: FAILED (no dialog)"; return $false }
        Start-Sleep -Milliseconds 500 # the dialog runs
        [Keys]::SetText([Keys]::Control($dialog, "Edit", @()), $text)
        [Keys]::Click($ok)
        $saved = $false
        for ($i = 0; $i -lt 20 -and -not $saved; $i++) {
            Start-Sleep -Milliseconds 250
            $saved = (Test-Path $path) -and [bool](Select-String -Path $path -SimpleMatch $text -Quiet)
        }
        Write-Host "add in ${tab}: $(if ($saved) { 'ok' } else { "FAILED (not in $file)" })"
        return $saved
    }
    finally {
        # Gone before the next one, which would only bring this window forward.
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        $process.WaitForExit(5000) | Out-Null
        Remove-Item $path -ErrorAction SilentlyContinue
        [Keys]::Reload() | Out-Null
    }
}
$results += Add-In-Settings "learning" @("Add…", "추가…") "arasotest" "dictionary.json"
$results += Add-In-Settings "apps" @("Add App…", "앱 추가…") "arasotest.exe" "apps.json"

Write-Host "machine: $env:PROCESSOR_ARCHITECTURE"
# Screenshots of what Araso draws, for looking at the design (ARASO_SCREENSHOTS: the folder; CI
# uploads it). Not on a runner without a desktop.
if ($env:ARASO_SCREENSHOTS -and $env:PROCESSOR_ARCHITECTURE -ne "ARM64") {
    New-Item -ItemType Directory -Force $env:ARASO_SCREENSHOTS | Out-Null
    Add-Type -AssemblyName System.Drawing
    # The window and what is drawn around it (`below`: room for the strip or the card; `left`: room
    # for them before the window, as they start under the word's first letter).
    function Shot([string]$name, [IntPtr]$window, [int]$below = 0, [int]$left = 0) {
        $rect = New-Object Keys+RECT
        # A window that never came up is reported, not failed: the shots are for looking at the design.
        if ($window -eq [IntPtr]::Zero -or -not [Keys]::GetWindowRect($window, [ref]$rect)) {
            Write-Host "screenshot: $name (no window)"
            return
        }
        $width = $rect.Right - $rect.Left + $left
        $height = $rect.Bottom - $rect.Top + $below
        $bitmap = New-Object System.Drawing.Bitmap $width, $height
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $graphics.CopyFromScreen($rect.Left - $left, $rect.Top, 0, 0, $bitmap.Size)
        $bitmap.Save((Join-Path $env:ARASO_SCREENSHOTS "$name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $graphics.Dispose(); $bitmap.Dispose()
        Write-Host "screenshot: $name"
    }
    function Kept([string]$kind) { $f = Open-Field $kind; Ready $f $kind | Out-Null; return $f }

    # A classic app: the word drawn at the caret.
    $f = Kept $classic
    Send-Keys "gksrmf dkssud"; Start-Sleep -Milliseconds 700
    Shot "1-classic-app-word-at-caret" $f.window 40
    Stop-Process -Id $f.process.Id -Force
    # A TSF app: the word composed in the text, underlined; then the pause indicator.
    $f = Kept "wpf"
    Send-Keys "gksrmf dkssud"; Start-Sleep -Milliseconds 700
    Shot "2-tsf-app-composing" $f.window 40
    Send-Keys " "; Tap 0x1D; Start-Sleep -Milliseconds 150
    Shot "3-paused" $f.window 60
    Tap 0x1D; Start-Sleep -Milliseconds 150
    Shot "4-resumed" $f.window 60
    Stop-Process -Id $f.process.Id -Force

    # Japanese on, for kana and the kanji candidates (the host reads settings.json as it starts).
    $settings = Join-Path $env:APPDATA "Araso\settings.json"
    New-Item -ItemType Directory -Force (Split-Path $settings) | Out-Null
    [IO.File]::WriteAllText($settings, '{ "japanese": true, "liveConversion": false }')
    Start-Host
    $f = Kept "wpf"
    Send-Keys "kyouhaiitenki"; Start-Sleep -Milliseconds 700
    Shot "5-japanese-kana" $f.window 40
    Send-Keys " "; Start-Sleep -Milliseconds 900
    Shot "6-kanji-conversion" $f.window 320 40
    Send-Keys " "; Start-Sleep -Milliseconds 700
    Shot "7-kanji-candidates" $f.window 320 40
    Stop-Process -Id $f.process.Id -Force

    # The switch key's strip, and what a correction did: the first one noted (a pencil), the
    # second learned (a check), the remembered reading marked in the strip after that.
    $f = Kept "wpf"
    Send-Keys "hello "; Tap 0x38; Start-Sleep -Milliseconds 300
    Shot "8-readings-strip" $f.window 80 40
    Tap 0x38; Start-Sleep -Milliseconds 300
    Shot "9-readings-strip-next" $f.window 80 40
    Tap 0x38; Tap 0x38; Start-Sleep -Milliseconds 200 # round to the first switch again
    Send-Keys "x"; Start-Sleep -Milliseconds 550
    Shot "10-correction-noted" $f.window 80 40
    Start-Sleep -Milliseconds 1800
    Send-Keys " hello "; Tap 0x38; Start-Sleep -Milliseconds 300
    Shot "11-readings-corrected-once" $f.window 80 40
    Send-Keys "x"; Start-Sleep -Milliseconds 650
    Shot "12-correction-learned" $f.window 80 40
    Start-Sleep -Milliseconds 1800
    Send-Keys " hello "; Tap 0x38; Start-Sleep -Milliseconds 300
    Shot "13-readings-remembered" $f.window 80 40
    Stop-Process -Id $f.process.Id -Force

    # The long press's guesses: right Alt held past the tap's half second, what each changed marked.
    $f = Kept "wpf"
    Send-Keys "dlrj "; Hold 0x38
    Shot "13a-guess-card" $f.window 240 40
    Tap 0x50; Start-Sleep -Milliseconds 300 # the next guess
    Shot "13b-guess-card-next" $f.window 240 40
    [Keys]::Key(0x01, $false, $false); Start-Sleep -Milliseconds 60; [Keys]::Key(0x01, $true, $false); Start-Sleep -Milliseconds 300
    Send-Keys "xqzv "; Hold 0x38
    Shot "13c-no-guesses" $f.window 80 40
    Stop-Process -Id $f.process.Id -Force

    # The same in dark mode: the strip and the card on navy paper.
    $personalize = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
    $light = (Get-ItemProperty $personalize -ErrorAction SilentlyContinue).AppsUseLightTheme
    New-Item -Force $personalize -ErrorAction SilentlyContinue | Out-Null
    Set-ItemProperty $personalize AppsUseLightTheme 0
    $f = Kept "wpf"
    Send-Keys "kyouhaiitenki "; Start-Sleep -Milliseconds 900
    Shot "14-dark-kanji-candidates" $f.window 320 40
    Stop-Process -Id $f.process.Id -Force
    $f = Kept "wpf"
    Send-Keys "dkssud "; Tap 0x38; Start-Sleep -Milliseconds 300
    Shot "15-dark-readings-strip" $f.window 80 40
    Stop-Process -Id $f.process.Id -Force
    $f = Kept "wpf"
    Send-Keys "dlrj "; Hold 0x38
    Shot "15a-dark-guess-card" $f.window 240 40
    Stop-Process -Id $f.process.Id -Force
    if ($null -eq $light) { Remove-ItemProperty $personalize AppsUseLightTheme -ErrorAction SilentlyContinue }
    else { Set-ItemProperty $personalize AppsUseLightTheme $light }

    # The settings window, every tab; Try Typing with a few words in it.
    foreach ($tab in "general", "keys", "apps", "learning", "about") {
        $process = Start-Process -FilePath "$folder\ArasoHost.exe" -ArgumentList "--settings", $tab -PassThru
        for ($i = 0; $i -lt 60 -and $process.MainWindowHandle -eq [IntPtr]::Zero; $i++) { Start-Sleep -Milliseconds 250; $process.Refresh() }
        [Keys]::Front($process.MainWindowHandle) | Out-Null
        Start-Sleep -Seconds 2
        Shot "settings-$tab" $process.MainWindowHandle
        # Gone before the next tab: a settings window still there takes the next tab itself, and
        # the new process quits without a window of its own.
        Stop-Process -Id $process.Id -Force
        $process.WaitForExit(5000) | Out-Null
    }
    $f = Kept "host"
    Send-Keys "dkssud hello kyouha "; Start-Sleep -Milliseconds 900
    Shot "settings-typing" $f.window
    Stop-Process -Id $f.process.Id -Force
    Remove-Item $settings -ErrorAction SilentlyContinue
}

if (Test-Path $log) { Write-Host "--- araso.log"; Get-Content $log | Select-String -NotMatch "scan code" | Select-Object -Last 100 | Out-Host }
reg query "HKCU\Software\Microsoft\CTF\TIP" /s 2>$null | Select-String -Pattern "6D6C7D5F" | Out-Host
reg query "HKLM\Software\Microsoft\CTF\TIP\{6D6C7D5F-3B7F-4F0E-9A2C-417261736F01}" /s 2>$null | Select-Object -First 20 | Out-Host
Get-WinUserLanguageList | Format-List | Out-Host
if ($created -contains $false) { throw "the text service couldn't be created" }
if ($results -contains $false) {
    Get-ChildItem "$env:APPDATA\Araso" -ErrorAction SilentlyContinue | Select-Object Name | Out-Host
    if ($script:unfocused) { Write-Host "never in front (the runner, not Araso): $($script:unfocused -join ', ')" }
    throw "typing test failed"
}
Write-Host "typing test: ok"
