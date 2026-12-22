// When a text service tries a host that doesn't answer again (windows/tip/HostRest.h).
#include "../tip/HostRest.h"

#include <cstdio>

static int failures = 0;

static void Expect(bool ok, const char *what) {
    if (ok) return;
    std::printf("FAILED: %s\n", what);
    failures++;
}

int main() {
    araso::HostRest rest;
    Expect(!rest.Resting(0) && !rest.Doubtful(), "a new connection tries at once");
    uint64_t now = 100000;
    for (uint64_t length : {2000, 4000, 8000, 16000, 16000}) {
        rest.Failed(now);
        Expect(rest.Doubtful(), "doubtful after a failure");
        Expect(rest.Resting(now) && rest.Resting(now + length - 1), "rests after a failure");
        Expect(!rest.Resting(now + length), "tries again after the rest");
        now += length;
    }
    rest.Answered();
    Expect(!rest.Resting(now) && !rest.Doubtful(), "an answer ends it");
    rest.Failed(now);
    Expect(!rest.Resting(now + 2000), "the next rest is short again");
    std::printf("host rest: %s\n", failures ? "FAILED" : "ok");
    return failures ? 1 : 0;
}
