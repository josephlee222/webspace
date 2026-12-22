#pragma once
// The app's side of a channel to the network worker (web_net.js): a struct
// both see in the shared memory, with a byte ring each way. The app's threads
// wait on `signal`, which the worker bumps whenever something changed. What
// the worker is asked to do goes through one inbox, so nothing here waits for
// the page's main thread, which a busy frame can hold for seconds.

#include <atomic>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace webspace::web {

// What the worker is asked to do (its OPS).
enum class Op { Request = 0, Open = 1, Close = 2 };

// The words web_net.js names at its top, in this order.
struct Shared {
    std::atomic<int32_t> state, released, cancel, signal, in_w, in_r, out_w, out_r;
    int32_t in_cap, out_cap;
    uint8_t *in, *out;
    int32_t status;
    const char* text;
    int32_t text_len;
    const char* body;
    int32_t body_len;
};
static_assert(sizeof(Shared) == 17 * 4, "web_net.js reads this as 32-bit words");

class Channel {
public:
    // `text` and `body` are kept as long as the worker may read them.
    static Channel* make(int32_t state, std::string text, std::string body, size_t in_cap, size_t out_cap);
    // Gives the channel up. Its memory goes once the worker has let go too.
    static void drop(Channel* c);

    void post(Op op);
    int32_t state() const { return shared_.state.load(); }
    int32_t status() const { return shared_.status; }

    // Bytes waiting; takes up to `max` of them (all of `max` when `whole`).
    size_t waiting() const;
    size_t take(uint8_t* to, size_t max);
    // The next length and bytes, when all of it is in. False when not.
    bool take_frame(std::vector<uint8_t>& frame);
    bool put_frame(std::span<const uint8_t> frame);
    // Bytes put that the worker has not sent on.
    size_t unsent() const;

    // Waits for the worker to change something since `seen` (from signal()).
    int32_t signal() const { return shared_.signal.load(); }
    void wait(int32_t seen, int ms);

private:
    Channel() = default;
    void peek(uint32_t at, uint8_t* to, size_t n) const;

    Shared shared_{};
    std::string text_, body_;
    std::vector<uint8_t> in_, out_;
};

}  // namespace webspace::web
