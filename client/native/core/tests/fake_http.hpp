#pragma once
// In-memory HttpTransport for tests: serves fixed resources, honours Range
// and If-None-Match, and can inject failures.

#include <atomic>
#include <chrono>
#include <functional>
#include <map>
#include <mutex>
#include <string>
#include <thread>

#include "webspace/core/http.hpp"

namespace webspace::test {

struct FakeResource {
    int status = 200;
    std::string body;
    core::HttpHeaders headers;  // extra headers (Location, Content-Type, ETag)
    bool ignore_range = false;
    int fail_times = 0;     // fail the first N requests with a network error...
    size_t fail_after = 0;  // ...after sending this many body bytes
    int error_times = 0;    // answer the first N requests with error_status
    int error_status = 503;
    std::chrono::milliseconds delay{0};  // before the head, per request
    std::function<void()> on_fetch;      // runs on the worker before the head (e.g. to block it)
};

class FakeTransport : public core::HttpTransport {
public:
    std::map<std::string, FakeResource> resources;
    std::vector<core::HttpRequest> log;
    std::atomic<int> active{0};
    std::map<std::string, int> max_active_per_host;
    std::mutex mu;

    FakeResource& add(const std::string& url, std::string body, int status = 200) {
        std::lock_guard lock(mu);
        auto& r = resources[url];
        r.body = std::move(body);
        r.status = status;
        return r;
    }

    int requests_to(const std::string& url) {
        std::lock_guard lock(mu);
        int n = 0;
        for (const auto& r : log) n += r.url == url;
        return n;
    }

    core::HttpResult fetch(const core::HttpRequest& req, core::HttpSink& sink) override {
        FakeResource res;
        const std::string host = host_of(req.url);
        {
            std::lock_guard lock(mu);
            log.push_back(req);
            auto it = resources.find(req.url);
            if (it == resources.end()) {
                res.status = 404;
            } else {
                res = it->second;
                if (it->second.fail_times > 0) --it->second.fail_times;
                if (it->second.error_times > 0) --it->second.error_times;
            }
            int& n = per_host_[host];
            ++n;
            max_active_per_host[host] = std::max(max_active_per_host[host], n);
        }
        struct Leave {
            FakeTransport* t;
            std::string host;
            ~Leave() {
                std::lock_guard lock(t->mu);
                --t->per_host_[host];
            }
        } leave{this, host};

        if (res.on_fetch) res.on_fetch();
        if (res.delay.count()) std::this_thread::sleep_for(res.delay);
        core::HttpResponseHead head;
        head.headers = res.headers;
        if (res.error_times > 0) {
            head.status = res.error_status;
            sink.on_head(head);
            return {core::HttpOutcome::Complete, {}};
        }
        std::string body = res.body;
        head.status = res.status;
        const std::string_view inm = core::header(req.headers, "if-none-match");
        const std::string_view etag = core::header(res.headers, "etag");
        if (res.status == 200 && !inm.empty() && inm == etag) {
            head.status = 304;
            sink.on_head(head);
            return {core::HttpOutcome::Complete, {}};
        }
        const std::string_view range = core::header(req.headers, "range");
        if (res.status == 200 && !range.empty() && !res.ignore_range) {
            const size_t from = std::stoull(std::string(range.substr(6)));
            if (from >= body.size()) {
                head.status = 416;
                sink.on_head(head);
                return {core::HttpOutcome::Complete, {}};
            }
            head.status = 206;
            head.headers.emplace_back("Content-Range", "bytes " + std::to_string(from) + "-" +
                                                           std::to_string(body.size() - 1) + "/" +
                                                           std::to_string(body.size()));
            body = body.substr(from);
        }
        head.headers.emplace_back("Content-Length", std::to_string(body.size()));
        if (!sink.on_head(head)) return {core::HttpOutcome::Cancelled, {}};
        const bool fail = res.fail_times > 0;
        const size_t limit = fail ? std::min(res.fail_after, body.size()) : body.size();
        for (size_t off = 0; off < limit; off += 4096) {
            const size_t n = std::min<size_t>(4096, limit - off);
            if (!sink.on_body({reinterpret_cast<const uint8_t*>(body.data() + off), n})) {
                return {core::HttpOutcome::Cancelled, {}};
            }
        }
        if (fail) return {core::HttpOutcome::Network, "connection reset"};
        return {core::HttpOutcome::Complete, {}};
    }

private:
    static std::string host_of(const std::string& url) {
        const auto s = url.find("://");
        const auto e = url.find('/', s + 3);
        return url.substr(0, e);
    }
    std::map<std::string, int> per_host_;
};

}  // namespace webspace::test
