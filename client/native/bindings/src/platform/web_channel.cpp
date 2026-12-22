#include "web_channel.hpp"

#include <emscripten.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <memory>
#include <mutex>
#include <thread>

#include "web_net_js.hpp"  // kWebNetJs: web_net.js, made by CMake

namespace webspace::web {

namespace {

constexpr int32_t kInboxSlots = 256;

// The words web_net.js names at its top, in this order.
struct Inbox {
    std::atomic<int32_t> bell;  // bumped for new slots and for bytes in any channel's out ring
    std::atomic<int32_t> written, read;
    struct Slot {
        int32_t op;
        Shared* channel;
    } slots[kInboxSlots];
};
static_assert(sizeof(Inbox) == (3 + 2 * kInboxSlots) * 4, "web_net.js reads this as 32-bit words");

std::once_flag g_started;
std::mutex g_mu;  // the inbox's writers, and g_dropped
Inbox g_inbox;
std::vector<std::unique_ptr<Channel>> g_dropped;  // waiting for the worker to let go

void ring_worker() {
    g_inbox.bell.fetch_add(1);
    __builtin_wasm_memory_atomic_notify(reinterpret_cast<int*>(&g_inbox.bell), 1);
}

// Only the page's main thread can start a worker that outlives this thread.
void start_worker() {
    // clang-format off
    MAIN_THREAD_ASYNC_EM_ASM({
        var source = new TextDecoder().decode(new Uint8Array(wasmMemory.buffer).slice($0, $0 + $1));
        var worker = new Worker(URL.createObjectURL(new Blob([source], {type: "text/javascript"})), {name: "webspace-net"});
        worker.onerror = function(e) { console.error("network worker: " + e.message); };
        worker.postMessage({memory: wasmMemory, inbox: $2, slots: $3});
        globalThis.webspaceNet = worker;  // or it is collected
    }, kWebNetJs, sizeof(kWebNetJs) - 1, &g_inbox, kInboxSlots);
    // clang-format on
}

}  // namespace

Channel* Channel::make(int32_t state, std::string text, std::string body, size_t in_cap, size_t out_cap) {
    auto* c = new Channel();
    c->text_ = std::move(text);
    c->body_ = std::move(body);
    c->in_.resize(in_cap);
    c->out_.resize(out_cap);
    Shared& s = c->shared_;
    s.state = state;
    s.in_cap = static_cast<int32_t>(in_cap);
    s.out_cap = static_cast<int32_t>(out_cap);
    s.in = c->in_.data();
    s.out = c->out_.data();
    s.text = c->text_.data();
    s.text_len = static_cast<int32_t>(c->text_.size());
    s.body = c->body_.data();
    s.body_len = static_cast<int32_t>(c->body_.size());
    return c;
}

void Channel::drop(Channel* c) {
    c->shared_.cancel = 1;
    std::lock_guard lock(g_mu);
    g_dropped.emplace_back(c);
    std::erase_if(g_dropped, [](const auto& d) { return d->shared_.released.load() != 0; });
}

void Channel::post(Op op) {
    std::call_once(g_started, start_worker);
    std::unique_lock lock(g_mu);
    // Room for more than the app ever has open; the worker empties it at once.
    while (g_inbox.written.load() - g_inbox.read.load() >= kInboxSlots) {
        lock.unlock();
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
        lock.lock();
    }
    const int32_t w = g_inbox.written.load();
    g_inbox.slots[w % kInboxSlots] = {static_cast<int32_t>(op), &shared_};
    g_inbox.written = w + 1;
    ring_worker();
}

size_t Channel::waiting() const {
    return static_cast<uint32_t>(shared_.in_w.load()) - static_cast<uint32_t>(shared_.in_r.load());
}

void Channel::peek(uint32_t at, uint8_t* to, size_t n) const {
    const size_t cap = in_.size();
    const size_t from = at % cap;
    const size_t first = std::min(n, cap - from);
    std::memcpy(to, in_.data() + from, first);
    std::memcpy(to + first, in_.data(), n - first);
}

size_t Channel::take(uint8_t* to, size_t max) {
    const size_t n = std::min(max, waiting());
    const auto r = static_cast<uint32_t>(shared_.in_r.load());
    peek(r, to, n);
    shared_.in_r = static_cast<int32_t>(r + static_cast<uint32_t>(n));
    return n;
}

bool Channel::take_frame(std::vector<uint8_t>& frame) {
    const size_t have = waiting();
    if (have < 4) return false;
    const auto r = static_cast<uint32_t>(shared_.in_r.load());
    uint32_t len = 0;
    peek(r, reinterpret_cast<uint8_t*>(&len), 4);
    if (have < 4 + static_cast<size_t>(len)) return false;
    frame.resize(len);
    if (len > 0) peek(r + 4, frame.data(), len);
    shared_.in_r = static_cast<int32_t>(r + 4 + len);
    return true;
}

bool Channel::put_frame(std::span<const uint8_t> frame) {
    const size_t cap = out_.size();
    const auto w = static_cast<uint32_t>(shared_.out_w.load());
    if (cap - unsent() < 4 + frame.size()) return false;
    const auto len = static_cast<uint32_t>(frame.size());
    auto copy = [&](uint32_t at, const uint8_t* data, size_t n) {
        const size_t from = at % cap;
        const size_t first = std::min(n, cap - from);
        std::memcpy(out_.data() + from, data, first);
        std::memcpy(out_.data(), data + first, n - first);
    };
    copy(w, reinterpret_cast<const uint8_t*>(&len), 4);
    copy(w + 4, frame.data(), frame.size());
    shared_.out_w = static_cast<int32_t>(w + 4 + len);
    ring_worker();
    return true;
}

size_t Channel::unsent() const {
    return static_cast<uint32_t>(shared_.out_w.load()) - static_cast<uint32_t>(shared_.out_r.load());
}

void Channel::wait(int32_t seen, int ms) {
    __builtin_wasm_memory_atomic_wait32(reinterpret_cast<int*>(&shared_.signal), seen, int64_t{ms} * 1000 * 1000);
}

}  // namespace webspace::web
