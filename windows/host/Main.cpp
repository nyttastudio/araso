// ArasoHost.exe, what the Araso app is on macOS (main.swift):
//   --server                     the input method's host (the default; started at sign-in)
//   --settings [tab]             the settings window: general, keys, apps, typing, learning, about
//   --vim insert|normal|off [--app <exe>]   vim's mode (scripts/vim), passed to the host
//   --register | --unregister    turn the input method on or off for this user (the installer)
//   --selftest                   load every model through the bridge and exit 0 when all work
//   --load-text-service          create the text service as TSF does (COM, in this process) and say
//                                which DLL came: on ARM64 Windows, the forwarder's x64 build here
//   --appcontainer-test          start this exe in an AppContainer (as a Store app runs) and exit 0
//                                when that copy reached the host's pipe and attached (--attach-test)
//   --low-integrity-test         the same at low integrity, as a browser's older sandbox runs
#include "../common/Common.h"
#include "Bridge.h"
#include "Server.h"
#include "Settings.h"

#include <commctrl.h>
#include <objbase.h>
#include <shellapi.h>

#include <cstdio>
#include <string>
#include <vector>

using namespace araso;

namespace {

std::vector<std::wstring> Arguments() {
    int count = 0;
    LPWSTR *list = CommandLineToArgvW(GetCommandLineW(), &count);
    std::vector<std::wstring> out;
    for (int k = 1; k < count; k++) out.push_back(list[k]);
    LocalFree(list);
    return out;
}

std::wstring After(const std::vector<std::wstring> &args, const wchar_t *flag) {
    for (size_t k = 0; k + 1 < args.size(); k++) {
        if (args[k] == flag) return args[k + 1];
    }
    return L"";
}

bool Has(const std::vector<std::wstring> &args, const wchar_t *flag) {
    for (const auto &arg : args) if (arg == flag) return true;
    return false;
}

/// Vim's mode change: handed to the host, which tells the text field's session.
int Vim(const std::vector<std::wstring> &args) {
    std::wstring mode = After(args, L"--vim");
    if (mode != L"insert" && mode != L"normal" && mode != L"off") return 2;
    Json signal = Json::object();
    signal.set("vim", Utf8(mode));
    std::wstring app = After(args, L"--app");
    if (!app.empty()) {
        CharLowerBuffW(app.data(), static_cast<DWORD>(app.size()));
        signal.set("app", Utf8(app));
    }
    HWND host = FindWindowW(kHostWindowClass, nullptr);
    if (!host) return 1;
    std::string data = signal.dump();
    COPYDATASTRUCT copy = {kCopyVim, static_cast<DWORD>(data.size()), data.data()};
    SendMessageTimeoutW(host, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&copy), SMTO_ABORTIFHUNG, 1000, nullptr);
    return 0;
}

/// Adds Araso to (or takes it off) this user's input methods: what the user does in Settings →
/// Time & language → Language → Korean → Keyboards. The installer runs it as the user.
int Register(bool add) {
    using InstallFn = BOOL(WINAPI *)(LPCWSTR, DWORD);
    HMODULE input = LoadLibraryW(L"input.dll");
    auto install = input ? reinterpret_cast<InstallFn>(GetProcAddress(input, "InstallLayoutOrTip")) : nullptr;
    if (!install) return 1;
    // 0412 (Korean), the text service's CLSID and its profile (windows/tip/Tsf.h).
    const wchar_t *profile = L"0412:{6D6C7D5F-3B7F-4F0E-9A2C-417261736F01}{6D6C7D5F-3B7F-4F0E-9A2C-417261736F02}";
    BOOL ok = install(profile, add ? 0 : 1 /* ILOT_UNINSTALL */);
    FreeLibrary(input);
    return ok ? 0 : 1;
}

/// Every model loads from the install and decides as it should (for the installer's build), and the
/// settings model (About) says `version` when one is given.
int SelfTest(const std::string &version) {
    std::wstring error;
    if (!Bridge::Shared().Start(error)) {
        Log("selftest: %s", Utf8(error).c_str());
        return 1;
    }
    auto decide = [](const char *keys) {
        Json request = Json::object();
        request.set("op", "decide");
        request.set("keys", keys);
        return Bridge::Shared().Request(request)["decision"];
    };
    bool english = decide("hello")["language"].asString() == "english";
    bool korean = decide("dkssud")["output"].asString() == "안녕";
    Json readings = Json::object();
    readings.set("op", "readings");
    readings.set("keys", "rk");
    bool strings = !L("Araso Settings…").empty();
    bool choices = Bridge::Shared().Request(readings)["choices"].size() >= 2;
    Json settings = Json::object();
    settings.set("op", "settings");
    std::string shown = Bridge::Shared().Request(settings)["settings"]["version"].asString();
    bool versions = version.empty() || shown == version;
    bool ok = english && korean && strings && choices && versions;
    Log("selftest: english %d korean %d readings %d version %d", english, korean, choices, versions);
    // A console started it (the build): say so there too.
    if (AttachConsole(ATTACH_PARENT_PROCESS)) {
        DWORD written = 0;
        const char *line = ok ? "selftest: ok\r\n" : "selftest: FAILED\r\n";
        WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), line, static_cast<DWORD>(strlen(line)), &written, nullptr);
        // The version this exe was built as, and the one the settings model gives back (About's).
        std::string built = "selftest: version " + Bridge::Version() + ", settings model " + shown + "\r\n";
        WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), built.c_str(), static_cast<DWORD>(built.size()), &written, nullptr);
    }
    return ok ? 0 : 1;
}

/// Creates the text service through COM, as TSF does in an app, and says which DLL served it.
int LoadTextService() {
    HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    CLSID clsid = {};
    CLSIDFromString(L"{6D6C7D5F-3B7F-4F0E-9A2C-417261736F01}", &clsid);
    IUnknown *service = nullptr;
    HRESULT hr = CoCreateInstance(clsid, nullptr, CLSCTX_INPROC_SERVER, IID_IUnknown, reinterpret_cast<void **>(&service));
    std::string line = "text service: ";
    if (SUCCEEDED(hr) && service) {
        line += "created";
        for (const wchar_t *name : {L"ArasoTipX64.dll", L"ArasoTipArm64.dll", L"ArasoTip.dll"}) {
            if (HMODULE module = GetModuleHandleW(name)) {
                wchar_t path[MAX_PATH] = L"";
                GetModuleFileNameW(module, path, MAX_PATH);
                line += ", " + Utf8(path);
            }
        }
        service->Release();
    } else {
        char code[16];
        snprintf(code, sizeof code, "%08lx", static_cast<unsigned long>(hr));
        line += std::string("FAILED (") + code + ")";
    }
    line += "\r\n";
    if (AttachConsole(ATTACH_PARENT_PROCESS)) {
        DWORD written = 0;
        WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), line.c_str(), static_cast<DWORD>(line.size()), &written, nullptr);
    }
    Log("%s", line.c_str());
    if (SUCCEEDED(init)) CoUninitialize();
    return SUCCEEDED(hr) ? 0 : 1;
}

/// Whether this process may serve a pipe of the host's name, made as the host makes its own.
bool CanServe() {
    HANDLE pipe = CreateNamedPipeW(PipeName().c_str(), PIPE_ACCESS_DUPLEX,
                                   PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
                                   PIPE_UNLIMITED_INSTANCES, 64 * 1024, 64 * 1024, 0, nullptr);
    if (pipe == INVALID_HANDLE_VALUE) return false;
    CloseHandle(pipe);
    return true;
}

/// What a text service does first: open the host's pipe and attach. Exit 0 when it got a client id
/// and the host then refused it the settings, which are not a text service's to ask for. In a sandbox
/// it must not be able to serve the pipe itself, either (5).
int AttachTest() {
    wchar_t self[MAX_PATH] = L"";
    GetModuleFileNameW(nullptr, self, MAX_PATH);
    HANDLE pipe = OpenHostPipe(self);
    if (pipe == INVALID_HANDLE_VALUE) return 10 + static_cast<int>(GetLastError() % 100);
    if (Sandboxed() && CanServe()) {
        CloseHandle(pipe);
        return 5;
    }
    std::string answer;
    bool ok = Transact(pipe, R"({"op":"attach","app":"appcontainer-test.exe","window":0,"pid":0})", answer, 5000);
    std::string settings;
    bool asked = ok && Transact(pipe, R"({"op":"settings"})", settings, 5000);
    CloseHandle(pipe);
    if (!ok) return 2;
    if (!Json::parse(answer)["reply"]["client"].asInt()) return 3;
    return asked && Json::parse(settings)["error"].asString() == "not allowed" ? 0 : 4;
}

/// Starts this exe with --attach-test in an AppContainer, as a Store app's text service runs.
int AppContainerTest() {
    using Create = HRESULT(WINAPI *)(PCWSTR, PCWSTR, PCWSTR, PSID_AND_ATTRIBUTES, DWORD, PSID *);
    using Derive = HRESULT(WINAPI *)(PCWSTR, PSID *);
    HMODULE userenv = LoadLibraryW(L"userenv.dll");
    auto create = userenv ? reinterpret_cast<Create>(GetProcAddress(userenv, "CreateAppContainerProfile")) : nullptr;
    auto derive = userenv ? reinterpret_cast<Derive>(GetProcAddress(userenv, "DeriveAppContainerSidFromAppContainerName")) : nullptr;
    PSID sid = nullptr;
    const wchar_t *name = L"Araso.PipeTest";
    if (!create || !derive) return 20;
    // Out here it can be served: that the sandboxed copy can't is the pipe's permissions, nothing else.
    if (!CanServe()) return 23;
    if (FAILED(create(name, L"Araso pipe test", L"Araso pipe test", nullptr, 0, &sid)) && FAILED(derive(name, &sid))) return 21;

    SECURITY_CAPABILITIES capabilities = {};
    capabilities.AppContainerSid = sid;
    SIZE_T size = 0;
    InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
    std::vector<char> buffer(size);
    auto attributes = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(buffer.data());
    InitializeProcThreadAttributeList(attributes, 1, 0, &size);
    UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_SECURITY_CAPABILITIES, &capabilities,
                              sizeof capabilities, nullptr, nullptr);
    STARTUPINFOEXW startup = {};
    startup.StartupInfo.cb = sizeof startup;
    startup.lpAttributeList = attributes;
    wchar_t exe[MAX_PATH] = L"";
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    std::wstring command = L"\"" + std::wstring(exe) + L"\" --attach-test";
    PROCESS_INFORMATION process = {};
    DWORD code = 22;
    if (CreateProcessW(exe, command.data(), nullptr, nullptr, FALSE, EXTENDED_STARTUPINFO_PRESENT, nullptr, nullptr,
                       &startup.StartupInfo, &process)) {
        WaitForSingleObject(process.hProcess, 15000);
        GetExitCodeProcess(process.hProcess, &code);
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
    }
    DeleteProcThreadAttributeList(attributes);
    FreeSid(sid);
    Log("appcontainer test: %s (%lu)", code == 0 ? "attached" : "FAILED", static_cast<unsigned long>(code));
    return static_cast<int>(code);
}

/// Starts this exe with --attach-test at low integrity: not in an AppContainer, so it has to be able
/// to see that the host is what serves the pipe (OpenHostPipe).
int LowIntegrityTest() {
    HANDLE own = nullptr, low = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_DUPLICATE | TOKEN_QUERY | TOKEN_ADJUST_DEFAULT | TOKEN_ASSIGN_PRIMARY, &own)) return 20;
    BOOL ok = DuplicateTokenEx(own, 0, nullptr, SecurityImpersonation, TokenPrimary, &low);
    CloseHandle(own);
    if (!ok) return 21;
    BYTE sid[SECURITY_MAX_SID_SIZE];
    DWORD size = sizeof sid, code = 22;
    TOKEN_MANDATORY_LABEL label = {};
    label.Label.Attributes = SE_GROUP_INTEGRITY;
    label.Label.Sid = sid;
    if (CreateWellKnownSid(WinLowLabelSid, nullptr, sid, &size) &&
        SetTokenInformation(low, TokenIntegrityLevel, &label, sizeof label + size)) {
        wchar_t exe[MAX_PATH] = L"";
        GetModuleFileNameW(nullptr, exe, MAX_PATH);
        std::wstring command = L"\"" + std::wstring(exe) + L"\" --attach-test";
        STARTUPINFOW startup = {sizeof startup};
        PROCESS_INFORMATION process = {};
        if (CreateProcessAsUserW(low, exe, command.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup, &process)) {
            WaitForSingleObject(process.hProcess, 15000);
            GetExitCodeProcess(process.hProcess, &code);
            CloseHandle(process.hThread);
            CloseHandle(process.hProcess);
        } else {
            code = 100 + GetLastError() % 100;
        }
    }
    CloseHandle(low);
    Log("low integrity test: %s (%lu)", code == 0 ? "attached" : "FAILED", static_cast<unsigned long>(code));
    return static_cast<int>(code);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE, HINSTANCE, LPWSTR, int) {
    std::vector<std::wstring> args = Arguments();
    if (Has(args, L"--vim")) return Vim(args);
    if (Has(args, L"--register")) return Register(true);
    if (Has(args, L"--unregister")) return Register(false);
    if (Has(args, L"--load-text-service")) return LoadTextService();
    if (Has(args, L"--attach-test")) return AttachTest();
    if (Has(args, L"--appcontainer-test")) return AppContainerTest();
    if (Has(args, L"--low-integrity-test")) return LowIntegrityTest();

    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    INITCOMMONCONTROLSEX controls = {sizeof controls, ICC_STANDARD_CLASSES | ICC_LISTVIEW_CLASSES | ICC_TAB_CLASSES |
                                                       ICC_LINK_CLASS | ICC_BAR_CLASSES};
    InitCommonControlsEx(&controls);

    int result;
    if (Has(args, L"--selftest")) {
        result = SelfTest(Utf8(After(args, L"--selftest")));
    } else if (Has(args, L"--settings")) {
        std::wstring tab = After(args, L"--settings");
        result = RunSettings(tab.empty() || tab.rfind(L"--", 0) == 0 ? "general" : Utf8(tab));
    } else {
        Server server;
        result = server.Run();
    }
    CoUninitialize();
    return result;
}
