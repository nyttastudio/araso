// What a request over the pipe may ask. Any process of this user can open the pipe, sandboxed and
// low-integrity ones too (a text service runs inside them), so only what a text service sends gets
// through: not the settings window's requests, which go to the bridge in its own process, and not
// the host's own (a click in the strip). No Windows headers here: windows/tests runs it anywhere.
#pragma once

#include "../common/Json.h"

#include <string>

namespace araso {

/// Why a request from a connection whose `attach` got `connectionClient` (0: none yet) is refused,
/// as the answer's `error`; empty when it may go to the bridge.
std::string PipeRefusal(const Json &request, int connectionClient);

/// The answer to a refused request, in the shape of the bridge's.
std::string PipeRefusalAnswer(const std::string &error);

}  // namespace araso
