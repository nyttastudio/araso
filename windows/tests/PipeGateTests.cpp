// What the host lets through its pipe (windows/host/PipeGate.cpp). check-cross.sh runs it on the
// machine it builds on; pipe-test.ps1 asks the running host the same on Windows.
#include "../host/PipeGate.h"

#include <cstdio>

using araso::Json;
using araso::PipeRefusal;

static int failures = 0;

static void Expect(const char *request, int client, const std::string &expected) {
    std::string refusal = PipeRefusal(Json::parse(request), client);
    if (refusal == expected) return;
    std::printf("FAILED: %s on client %d: '%s', not '%s'\n", request, client, refusal.c_str(), expected.c_str());
    failures++;
}

int main() {
    for (const char *op : {"detach", "focus", "blur", "terminated", "test", "key", "keyUp", "pending", "place", "menu",
                           "menuSelect"}) {
        std::string name = std::string(R"({"op":")") + op + "\"";
        Expect((name + R"(,"client":3})").c_str(), 3, "");
        Expect((name + R"(,"client":4})").c_str(), 3, "unknown client");
        Expect((name + R"(,"client":3})").c_str(), 0, "unknown client");
        Expect((name + R"(,"client":0})").c_str(), 0, "unknown client");
        Expect((name + "}").c_str(), 3, "unknown client");
    }
    Expect(R"({"op":"attach","app":"notepad.exe"})", 0, "");
    Expect(R"({"op":"attach","app":"notepad.exe"})", 3, "");
    for (const char *op : {"choose", "pick", "pickGuess", "vim", "reload", "settings", "change", "release", "decide",
                           "readings", "shortcut", "Key", ""}) {
        std::string request = std::string(R"({"op":")") + op + R"(","client":3})";
        Expect(request.c_str(), 3, "not allowed");
        Expect(request.c_str(), 0, "not allowed");
    }
    Expect(R"({"op":"key","client":"3"})", 3, "unknown client");
    Expect(R"({"op":"key","client":3.5})", 3, "unknown client");
    Expect(R"({"op":"key","client":1e300})", 3, "unknown client");
    Expect(R"({"client":3})", 3, "not allowed");
    Expect(R"({"op":["key"],"client":3})", 3, "not allowed");
    Expect("[]", 3, "not allowed");
    Expect("not json", 3, "not allowed");

    // Swift's JSONDecoder reads the first of two keys of one name and Json the last, so the host
    // passes on what was checked, written again, with one of each.
    Json twice = Json::parse(R"({"op":"change","client":4,"op":"key","client":3})");
    if (!PipeRefusal(twice, 3).empty() || twice.dump() != R"({"op":"key","client":3})") {
        std::printf("FAILED: a key given twice passes on as %s\n", twice.dump().c_str());
        failures++;
    }
    Json answer = Json::parse(araso::PipeRefusalAnswer("not allowed"));
    if (answer["error"].asString() != "not allowed" || !answer["reply"]["ops"].isArray()) {
        std::printf("FAILED: the refusal's answer\n");
        failures++;
    }
    std::printf("pipe gate: %s\n", failures ? "FAILED" : "ok");
    return failures ? 1 : 0;
}
