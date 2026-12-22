// The web build's transports: core's HTTP and WebSocket interfaces over the
// browser's fetch and WebSocket, which live in a worker of their own
// (web_net.js). Everything here runs on the app's worker threads.

#include "../transports.hpp"

#include <algorithm>
#include <string_view>

#include "web_channel.hpp"
#include "webspace/core/credentials.hpp"
#include "webspace/core/url.hpp"

namespace webspace {

namespace {

using web::Channel;
using web::Op;

constexpr int kWaitMs = 50;  // how soon a cancelled request is noticed

class WebHttpTransport : public core::HttpTransport {
public:
    explicit WebHttpTransport(int idle_timeout_ms) : idle_timeout_ms_(idle_timeout_ms) {}

    core::HttpResult fetch(const core::HttpRequest& request, core::HttpSink& sink) override {
        using core::HttpOutcome;
        core::UrlError ue = core::UrlError::None;
        const auto url = core::Url::parse(request.url, &ue);
        if (!url) return {HttpOutcome::Network, std::string("bad URL: ") + core::to_string(ue)};
        std::string text = request.method + "\n" + request.url + "\n" + std::to_string(idle_timeout_ms_);
        for (const auto& [k, v] : request.headers) text += "\n" + k + ": " + v;
        // A creator's draft: its editors' token on everything under it.
        if (core::header(request.headers, "Authorization").empty()) {
            const std::string cred = core::credentials::for_url(*url);
            if (!cred.empty()) text += "\nAuthorization: " + cred;
        }
        Channel* c = Channel::make(kWaiting, std::move(text), request.body, kInCap, 0);
        c->post(Op::Request);
        const core::HttpResult r = follow(*c, *url, request, sink);
        Channel::drop(c);
        return r;
    }

private:
    // The worker's states of a request.
    static constexpr int32_t kWaiting = 0, kHead = 1, kFailed = 3;
    static constexpr size_t kInCap = 512 * 1024;

    static core::HttpResult follow(Channel& c, const core::Url& url, const core::HttpRequest& request,
                                   core::HttpSink& sink) {
        using core::HttpOutcome;
        bool have_head = false;
        std::vector<uint8_t> chunk;
        for (;;) {
            const int32_t seen = c.signal();
            if (request.cancel && request.cancel->load(std::memory_order_relaxed)) return {HttpOutcome::Cancelled, {}};
            const int32_t state = c.state();  // before the bytes: what comes before the end is in by then
            if (!have_head && state != kWaiting && c.take_frame(chunk)) {
                have_head = true;
                if (!sink.on_head(parse_head(c.status(), chunk))) return {HttpOutcome::Cancelled, {}};
            }
            if (have_head && c.waiting() > 0) {
                chunk.resize(c.waiting());
                c.take(chunk.data(), chunk.size());
                if (!sink.on_body(chunk)) return {HttpOutcome::Cancelled, {}};
                continue;
            }
            if (state == kFailed) {
                return {HttpOutcome::Network, have_head ? "connection lost" : "cannot connect to " + url.host()};
            }
            if (state > kHead) return {HttpOutcome::Complete, {}};
            c.wait(seen, kWaitMs);
        }
    }

    static core::HttpResponseHead parse_head(int status, const std::vector<uint8_t>& text) {
        core::HttpResponseHead head;
        head.status = status;
        std::string_view rest(reinterpret_cast<const char*>(text.data()), text.size());
        while (!rest.empty()) {
            const std::string_view line = rest.substr(0, rest.find('\n'));
            rest.remove_prefix(std::min(rest.size(), line.size() + 1));
            const auto colon = line.find(": ");
            if (colon != std::string_view::npos)
                head.headers.emplace_back(line.substr(0, colon), line.substr(colon + 2));
        }
        return head;
    }

    int idle_timeout_ms_;
};

class WebWsTransport : public core::WsTransport {
public:
    ~WebWsTransport() override { close(); }

    bool open(const std::string& url, const std::vector<std::string>& protocols) override {
        close();
        std::string text = url;
        for (const auto& p : protocols) text += "\n" + p;
        channel_ = Channel::make(static_cast<int32_t>(core::WsState::Connecting), std::move(text), {}, kCap, kCap);
        channel_->post(Op::Open);
        return true;
    }
    void poll() override {}  // the worker moves it along
    core::WsState state() override {
        // Frames that came in before the end are still to be read.
        return channel_ ? static_cast<core::WsState>(channel_->state()) : core::WsState::Closed;
    }
    bool receive(std::vector<uint8_t>& frame) override { return channel_ && channel_->take_frame(frame); }
    bool send(std::span<const uint8_t> frame) override {
        return state() == core::WsState::Open && channel_->put_frame(frame);
    }
    size_t unsent() override { return channel_ ? channel_->unsent() : 0; }
    void close() override {
        if (!channel_) return;
        channel_->post(Op::Close);
        Channel::drop(channel_);
        channel_ = nullptr;
    }

private:
    static constexpr size_t kCap = 256 * 1024;  // a frame is at most 64 KB
    Channel* channel_ = nullptr;
};

}  // namespace

std::unique_ptr<core::HttpTransport> make_http_transport(int idle_timeout_ms) {
    return std::make_unique<WebHttpTransport>(idle_timeout_ms);
}

std::unique_ptr<core::WsTransport> make_ws_transport() {
    return std::make_unique<WebWsTransport>();
}

}  // namespace webspace
