// How long a text service leaves a host that doesn't answer alone. Each key waits on the host's
// answer, so one that hangs would hold the app up for as long as the timeout at every key; instead
// the keys go to the app as typed until the rest is over, and then one key tries the host again.
// No Windows headers here: windows/tests runs it anywhere.
#pragma once

#include <algorithm>
#include <cstdint>

namespace araso {

class HostRest {
public:
    static constexpr uint64_t kFirst = 2000;
    static constexpr uint64_t kLongest = 16000;

    /// The host didn't answer: it is left alone from `now` (milliseconds), longer each time in a row.
    void Failed(uint64_t now) {
        length_ = length_ ? std::min(length_ * 2, kLongest) : kFirst;
        until_ = now + length_;
    }
    void Answered() { length_ = until_ = 0; }

    bool Resting(uint64_t now) const { return now < until_; }
    /// Whether the last try failed: the next one is given less time.
    bool Doubtful() const { return length_ != 0; }

private:
    uint64_t length_ = 0;
    uint64_t until_ = 0;
};

}  // namespace araso
