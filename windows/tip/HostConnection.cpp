#include "HostConnection.h"

#include "Tsf.h"

namespace araso {

HostConnection::~HostConnection() { Close(); }

void HostConnection::Close() {
    if (pipe_ != INVALID_HANDLE_VALUE) CloseHandle(pipe_);
    pipe_ = INVALID_HANDLE_VALUE;
    client_ = 0;
}

/// The host installed with this DLL. The 32-bit and ARM64 ones sit in a subfolder (x86, arm64) of
/// the install folder.
static std::wstring HostPath() {
    wchar_t path[MAX_PATH] = L"";
    GetModuleFileNameW(g_instance, path, MAX_PATH);
    std::wstring folder = path;
    size_t slash = folder.find_last_of(L"\\/");
    if (slash == std::wstring::npos) return L"";
    folder = folder.substr(0, slash);
    std::wstring host = folder + L"\\ArasoHost.exe";
    if (GetFileAttributesW(host.c_str()) == INVALID_FILE_ATTRIBUTES) {
        size_t up = folder.find_last_of(L"\\/");
        if (up != std::wstring::npos) host = folder.substr(0, up) + L"\\ArasoHost.exe";
    }
    return host;
}

bool HostConnection::Connect() {
    if (pipe_ != INVALID_HANDLE_VALUE) return true;
    std::wstring host = HostPath();
    for (int attempt = 0; attempt < 2; attempt++) {
        pipe_ = OpenHostPipe(host);
        if (pipe_ != INVALID_HANDLE_VALUE) return true;
        DWORD error = GetLastError();
        if (error == ERROR_PIPE_BUSY) {
            // Every instance busy for a moment: another app's key.
            if (!WaitNamedPipeW(PipeName().c_str(), 100)) return false;
            continue;
        }
        if (error == ERROR_FILE_NOT_FOUND) LaunchHost(host);
        return false;
    }
    return false;
}

/// The host starts at sign-in (the installer's Run entry); if it isn't running, start it, at most
/// every ten seconds. A sandboxed app can't start processes: its keys pass until the host is up.
void HostConnection::LaunchHost(const std::wstring &host) {
    DWORD now = GetTickCount();
    if (lastLaunch_ && now - lastLaunch_ < 10000) return;
    lastLaunch_ = now;
    if (host.empty()) return;
    std::wstring command = L"\"" + host + L"\" --server";
    STARTUPINFOW startup = {sizeof startup};
    PROCESS_INFORMATION process = {};
    if (CreateProcessW(host.c_str(), command.data(), nullptr, nullptr, FALSE, DETACHED_PROCESS | CREATE_NO_WINDOW,
                       nullptr, nullptr, &startup, &process)) {
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
        Log("started the host");
    }
}

bool HostConnection::Send(const Json &request, Json &response, DWORD timeoutMs) {
    if (!Connect()) return false;
    std::string answer;
    if (!Transact(pipe_, request.dump(), answer, timeoutMs)) {
        Log("host didn't answer (%lu)", GetLastError());
        Close();
        return false;
    }
    bool ok = false;
    response = Json::parse(answer, &ok);
    return ok;
}

void HostConnection::Attach(const std::wstring &app, HWND window) {
    app_ = app;
    window_ = window;
    AttachNow(2000);
}

/// A new connection's first request, the one that tells a hung host: the others may time out on one
/// that is only slow, and are tried again on a new connection at once.
bool HostConnection::AttachNow(DWORD timeoutMs) {
    if (!Connect()) return false;
    Json request = Json::object();
    request.set("op", "attach");
    request.set("app", Utf8(app_));
    request.set("window", static_cast<double>(reinterpret_cast<uintptr_t>(window_)));
    request.set("pid", static_cast<double>(GetCurrentProcessId()));
    Json response;
    if (!Send(request, response, timeoutMs)) {
        rest_.Failed(GetTickCount64());
        return false;
    }
    rest_.Answered();
    client_ = response["reply"]["client"].asInt();
    return client_ != 0;
}

void HostConnection::Detach() {
    if (pipe_ == INVALID_HANDLE_VALUE || !client_) return;
    Json request = Json::object();
    request.set("op", "detach");
    request.set("client", client_);
    Json response;
    Send(request, response, 300);
    Close();
}

void HostConnection::LendForeground() {
    ULONG host = 0;
    if (Connect() && GetNamedPipeServerProcessId(pipe_, &host) && host) AllowSetForegroundWindow(host);
}

bool HostConnection::Request(Json request, Json &response, DWORD timeoutMs) {
    for (int attempt = 0; attempt < 2; attempt++) {
        if (!client_ && (rest_.Resting(GetTickCount64()) || !AttachNow(rest_.Doubtful() ? 500 : 1000))) return false;
        request.set("client", client_);
        if (!Send(request, response, timeoutMs)) {
            client_ = 0;
            continue;
        }
        if (response["error"].asString() == "unknown client") {
            client_ = 0;
            continue;
        }
        return true;
    }
    return false;
}

}  // namespace araso
