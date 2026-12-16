#include "PipeGate.h"

namespace araso {

std::string PipeRefusal(const Json &request, int connectionClient) {
    // What windows/tip sends; a new one there is added here.
    static const char *const allowed[] = {"attach", "detach", "focus",   "blur",  "terminated", "test",
                                          "key",    "keyUp",  "pending", "place", "menu",       "menuSelect"};
    const std::string &op = request["op"].asString();
    bool known = false;
    for (const char *name : allowed) known = known || op == name;
    if (!known) return "not allowed";
    if (op == "attach") return "";
    // The text service attaches again when it hears this (HostConnection::Request).
    const Json &client = request["client"];
    if (!connectionClient || !client.isNumber() || client.asNumber() != connectionClient) return "unknown client";
    return "";
}

std::string PipeRefusalAnswer(const std::string &error) {
    Json reply = Json::object();
    reply.set("handled", false);
    reply.set("ops", Json::array());
    Json answer = Json::object();
    answer.set("reply", reply);
    answer.set("error", error);
    return answer.dump();
}

}  // namespace araso
