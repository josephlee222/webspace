#include "godot_http.hpp"

#include <cstring>

#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/time.hpp>
#include <godot_cpp/classes/tls_options.hpp>

#include <string_view>

#include "transports.hpp"
#include "webspace/core/credentials.hpp"
#include "webspace/core/url.hpp"
#include "webspace/core/version.hpp"

using godot::HTTPClient;
using godot::Ref;

namespace webspace {

namespace {

constexpr size_t kMaxIdlePerOrigin = 6;

godot::String gs(std::string_view s) {
    return godot::String::utf8(s.data(), static_cast<int>(s.size()));
}

std::string ss(const godot::String& s) {
    const godot::CharString c = s.utf8();
    return {c.get_data(), static_cast<size_t>(c.length())};
}

uint64_t now_ms() {
    return godot::Time::get_singleton()->get_ticks_msec();
}

void nap() {
    godot::OS::get_singleton()->delay_usec(1000);
}

}  // namespace

std::unique_ptr<core::HttpTransport> make_http_transport(int idle_timeout_ms) {
    return std::make_unique<GodotHttpTransport>(idle_timeout_ms);
}

GodotHttpTransport::GodotHttpTransport(int idle_timeout_ms)
    : idle_timeout_ms_(idle_timeout_ms), user_agent_("Webspace/" + std::string(core::version())) {}

GodotHttpTransport::~GodotHttpTransport() {
    close_idle();
}

void GodotHttpTransport::close_idle() {
    std::lock_guard lock(mu_);
    for (auto& [origin, list] : idle_) {
        for (auto& c : list) c->close();
    }
    idle_.clear();
}

Ref<HTTPClient> GodotHttpTransport::borrow(const std::string& origin) {
    std::lock_guard lock(mu_);
    auto it = idle_.find(origin);
    if (it == idle_.end() || it->second.empty()) return {};
    Ref<HTTPClient> c = it->second.back();
    it->second.pop_back();
    return c;
}

void GodotHttpTransport::give_back(const std::string& origin, Ref<HTTPClient> c) {
    std::lock_guard lock(mu_);
    auto& list = idle_[origin];
    if (list.size() < kMaxIdlePerOrigin) list.push_back(std::move(c));
}

core::HttpResult GodotHttpTransport::fetch(const core::HttpRequest& request, core::HttpSink& sink) {
    using core::HttpOutcome;
    core::UrlError ue = core::UrlError::None;
    auto url = core::Url::parse(request.url, &ue);
    if (!url) return {HttpOutcome::Network, std::string("bad URL: ") + core::to_string(ue)};
    const std::string origin = url->origin();
    auto cancelled = [&] { return request.cancel && request.cancel->load(std::memory_order_relaxed); };

    // A kept-alive connection may have been closed by the server; one fresh
    // retry covers that without counting as a failed attempt.
    for (int round = 0; round < 2; ++round) {
        Ref<HTTPClient> c = round == 0 ? borrow(origin) : Ref<HTTPClient>();
        const bool reused = c.is_valid();
        if (reused && c->get_status() != HTTPClient::STATUS_CONNECTED) {
            c.unref();
            if (round == 0) continue;
        }
        if (!c.is_valid()) {
            c.instantiate();
            c->set_read_chunk_size(256 * 1024);
            Ref<godot::TLSOptions> tls = url->is_secure() ? godot::TLSOptions::client() : Ref<godot::TLSOptions>();
            if (c->connect_to_host(gs(url->host()), url->port(), tls) != godot::OK) {
                return {HttpOutcome::Network, "cannot connect to " + url->host()};
            }
            const uint64_t start = now_ms();
            for (;;) {
                c->poll();
                const auto st = c->get_status();
                if (st == HTTPClient::STATUS_CONNECTED) break;
                if (st != HTTPClient::STATUS_RESOLVING && st != HTTPClient::STATUS_CONNECTING) {
                    return {HttpOutcome::Network,
                            st == HTTPClient::STATUS_CANT_RESOLVE          ? "cannot resolve " + url->host()
                            : st == HTTPClient::STATUS_TLS_HANDSHAKE_ERROR ? "TLS handshake failed"
                                                                           : "cannot connect to " + url->host()};
                }
                if (cancelled()) return {HttpOutcome::Cancelled, {}};
                if (now_ms() - start > static_cast<uint64_t>(idle_timeout_ms_)) {
                    return {HttpOutcome::Network, "connect timed out"};
                }
                nap();
            }
        }

        godot::PackedStringArray headers;
        headers.push_back(gs("User-Agent: " + user_agent_));
        for (const auto& [k, v] : request.headers) headers.push_back(gs(k + ": " + v));
        // A creator's draft: its editors' token on everything under it.
        if (core::header(request.headers, "Authorization").empty()) {
            const std::string cred = core::credentials::for_url(*url);
            if (!cred.empty()) headers.push_back(gs("Authorization: " + cred));
        }
        std::string target = url->path();
        if (url->has_query()) target += "?" + url->query();
        godot::Error sent;
        if (request.method == "POST" || request.method == "PUT") {
            godot::PackedByteArray body;
            body.resize(static_cast<int64_t>(request.body.size()));
            if (!request.body.empty()) std::memcpy(body.ptrw(), request.body.data(), request.body.size());
            sent = c->request_raw(request.method == "PUT" ? HTTPClient::METHOD_PUT : HTTPClient::METHOD_POST,
                                  gs(target), headers, body);
        } else {
            // HEAD answers have no body; HTTPClient knows not to wait for one.
            sent = c->request(request.method == "HEAD" ? HTTPClient::METHOD_HEAD : HTTPClient::METHOD_GET, gs(target),
                              headers);
        }
        if (sent != godot::OK) {
            if (reused) continue;
            return {HttpOutcome::Network, "request failed"};
        }
        uint64_t last = now_ms();
        while (c->get_status() == HTTPClient::STATUS_REQUESTING) {
            c->poll();
            if (cancelled()) {
                c->close();
                return {HttpOutcome::Cancelled, {}};
            }
            if (now_ms() - last > static_cast<uint64_t>(idle_timeout_ms_)) {
                return {HttpOutcome::Network, "no response"};
            }
            nap();
        }
        if (!c->has_response()) {
            if (reused) continue;  // stale keep-alive connection
            return {HttpOutcome::Network, "connection closed without a response"};
        }

        core::HttpResponseHead head;
        head.status = c->get_response_code();
        const godot::PackedStringArray raw = c->get_response_headers();
        for (int64_t i = 0; i < raw.size(); ++i) {
            const std::string line = ss(raw[i]);
            const auto colon = line.find(':');
            if (colon == std::string::npos) continue;
            size_t v = colon + 1;
            while (v < line.size() && line[v] == ' ') ++v;
            head.headers.emplace_back(line.substr(0, colon), line.substr(v));
        }
        if (!sink.on_head(head)) {
            c->close();  // the rest of the body is unwanted: drop the connection
            return {HttpOutcome::Cancelled, {}};
        }

        last = now_ms();
        while (c->get_status() == HTTPClient::STATUS_BODY) {
            c->poll();
            const godot::PackedByteArray chunk = c->read_response_body_chunk();
            if (chunk.is_empty()) {
                if (cancelled()) {
                    c->close();
                    return {HttpOutcome::Cancelled, {}};
                }
                if (now_ms() - last > static_cast<uint64_t>(idle_timeout_ms_)) {
                    c->close();
                    return {HttpOutcome::Network, "download stalled"};
                }
                nap();
                continue;
            }
            last = now_ms();
            if (!sink.on_body({chunk.ptr(), static_cast<size_t>(chunk.size())})) {
                c->close();
                return {HttpOutcome::Cancelled, {}};
            }
        }
        const auto st = c->get_status();
        if (st == HTTPClient::STATUS_CONNECTED) {
            give_back(origin, std::move(c));  // keep-alive
            return {HttpOutcome::Complete, {}};
        }
        // Connection: close ends the body with a disconnect, which is a
        // complete response when the length matched (the sink checks sizes).
        if (st == HTTPClient::STATUS_DISCONNECTED) return {HttpOutcome::Complete, {}};
        return {HttpOutcome::Network, "connection lost"};
    }
    return {HttpOutcome::Network, "connection lost"};
}

}  // namespace webspace
