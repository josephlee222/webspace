#include "webspace/core/download.hpp"

#include <algorithm>
#include <charconv>

namespace webspace::core {

std::string_view header(const HttpHeaders& h, std::string_view name) {
    for (const auto& [k, v] : h) {
        if (k.size() == name.size() && std::equal(k.begin(), k.end(), name.begin(), [](char a, char b) {
                return (a | 0x20) == (b | 0x20);  // ASCII header names only
            })) {
            return v;
        }
    }
    return {};
}

const char* to_string(DownloadStatus s) {
    switch (s) {
        case DownloadStatus::Ok:
            return "ok";
        case DownloadStatus::Cancelled:
            return "cancelled";
        case DownloadStatus::OriginNotAllowed:
            return "origin not allowed";
        case DownloadStatus::NotFound:
            return "not found";
        case DownloadStatus::HttpError:
            return "HTTP error";
        case DownloadStatus::Network:
            return "network error";
        case DownloadStatus::TooLarge:
            return "too large";
        case DownloadStatus::HashMismatch:
            return "hash mismatch";
        case DownloadStatus::CacheError:
            return "cache error";
        case DownloadStatus::TooManyRedirects:
            return "too many redirects";
    }
    return "unknown";
}

namespace {

constexpr int kMaxRedirects = 5;

bool parse_u64(std::string_view s, uint64_t& out) {
    while (!s.empty() && s.front() == ' ') s.remove_prefix(1);
    while (!s.empty() && s.back() == ' ') s.remove_suffix(1);
    auto [p, ec] = std::from_chars(s.data(), s.data() + s.size(), out);
    return ec == std::errc() && p == s.data() + s.size() && !s.empty();
}

// "bytes 100-199/1000" -> start 100, total 1000 (0 if "*").
bool parse_content_range(std::string_view v, uint64_t& start, uint64_t& total) {
    if (!v.starts_with("bytes ")) return false;
    v.remove_prefix(6);
    const auto dash = v.find('-');
    const auto slash = v.find('/');
    if (dash == std::string_view::npos || slash == std::string_view::npos || dash > slash) return false;
    if (!parse_u64(v.substr(0, dash), start)) return false;
    const auto t = v.substr(slash + 1);
    total = 0;
    return t == "*" || parse_u64(t, total);
}

}  // namespace

// Streams one response into a cache writer.
class Downloader::Sink : public HttpSink {
public:
    Sink(Downloader& d, Job& job, AssetCache::Writer& w, uint64_t limit) : d_(d), job_(job), w_(w), limit_(limit) {}

    bool size_mismatch = false;
    int status = 0;
    std::string location;
    std::string etag;
    uint64_t total = 0;
    bool range_mismatch = false;
    bool too_large = false;
    bool write_failed = false;

    bool on_head(const HttpResponseHead& head) override {
        status = head.status;
        if (status >= 300 && status < 400) {
            location = std::string(header(head.headers, "location"));
            return false;  // the body of a redirect is not needed
        }
        if (status != 200 && status != 206) return false;
        etag = std::string(header(head.headers, "etag"));
        uint64_t len = 0;
        const bool has_len = parse_u64(header(head.headers, "content-length"), len);
        if (status == 206) {
            uint64_t start = 0, t = 0;
            if (!parse_content_range(header(head.headers, "content-range"), start, t) || start != w_.size()) {
                range_mismatch = true;  // start over without Range
                return false;
            }
            total = t ? t : (has_len ? start + len : 0);
        } else {
            if (w_.size() > 0 && !w_.restart()) {  // server ignored Range
                write_failed = true;
                return false;
            }
            total = has_len ? len : 0;
        }
        if (total && job_.req.bytes && total != job_.req.bytes) {
            size_mismatch = true;
            return false;
        }
        if (total > limit_) {
            too_large = true;
            return false;
        }
        report(true);
        return true;
    }

    bool on_body(std::span<const uint8_t> data) override {
        if (job_.cancelled.load(std::memory_order_relaxed)) return false;
        if (status != 200 && status != 206) return true;  // drained (not reached: head stops it)
        if (w_.size() + data.size() > limit_) {
            too_large = true;
            return false;
        }
        if (!w_.write(data)) {
            write_failed = true;
            return false;
        }
        report(false);
        return true;
    }

private:
    void report(bool force) {
        const uint64_t now = w_.size();
        if (!force && now - last_ < d_.opt_.progress_step) return;
        last_ = now;
        std::vector<std::pair<Ticket, std::function<void(const DownloadProgress&)>>> fns;
        {
            std::lock_guard lock(d_.mu_);
            for (const auto& w : job_.waiters) {
                if (w.on_progress) fns.emplace_back(w.ticket, w.on_progress);
            }
        }
        for (auto& [t, f] : fns) f(DownloadProgress{t, now, total});
    }

    Downloader& d_;
    Job& job_;
    AssetCache::Writer& w_;
    uint64_t limit_;
    uint64_t last_ = 0;
};

Downloader::Downloader(HttpTransport& transport, AssetCache& cache, DownloaderOptions options)
    : transport_(transport), cache_(cache), opt_(options) {
    opt_.workers = std::max(1, opt_.workers);
    opt_.per_origin = std::max(1, opt_.per_origin);
    threads_.reserve(static_cast<size_t>(opt_.workers));
    for (int i = 0; i < opt_.workers; ++i) threads_.emplace_back([this] { worker(); });
}

Downloader::~Downloader() {
    cancel_all();
    {
        std::lock_guard lock(mu_);
        stopping_ = true;
    }
    cv_.notify_all();
    for (auto& t : threads_) t.join();
}

bool Downloader::allowed(const Job& job, const Url& u) const {
    const std::string o = u.origin();
    if (o == job.origin) return true;
    const auto& list = job.req.allowed_origins;
    return std::find(list.begin(), list.end(), o) != list.end();
}

Downloader::Ticket Downloader::request(DownloadRequest req) {
    Ticket ticket;
    {
        std::lock_guard lock(mu_);
        ticket = next_ticket_++;
    }
    auto fail_now = [&](DownloadStatus s, std::string msg) {
        DownloadResult r;
        r.ticket = ticket;
        r.status = s;
        r.message = std::move(msg);
        if (req.on_done) req.on_done(r);
        return ticket;
    };
    for (auto& c : req.sha256) {
        if (c >= 'A' && c <= 'F') c = static_cast<char>(c - 'A' + 'a');
    }
    if (!req.sha256.empty() && !Sha256::is_hex_digest(req.sha256)) {
        return fail_now(DownloadStatus::HashMismatch, "invalid sha256 in request");
    }
    // The request URL itself must be allowed when a list is given (it is
    // what the manifest named), so check against the list or own origin.
    if (!req.allowed_origins.empty()) {
        const std::string o = req.url.origin();
        if (std::find(req.allowed_origins.begin(), req.allowed_origins.end(), o) == req.allowed_origins.end()) {
            return fail_now(DownloadStatus::OriginNotAllowed, o + " is not an allowed origin");
        }
    }
    if (!req.sha256.empty()) {
        if (auto p = cache_.get(req.sha256)) {
            if (req.pin) cache_.pin(req.sha256);
            DownloadResult r;
            r.ticket = ticket;
            r.sha256 = req.sha256;
            r.path = *p;
            r.from_cache = true;
            std::error_code ec;
            r.bytes = std::filesystem::file_size(*p, ec);
            if (req.on_progress) req.on_progress({ticket, r.bytes, r.bytes});
            if (req.on_done) req.on_done(r);
            return ticket;
        }
    }

    const std::string key = req.sha256.empty() ? req.url.without_fragment() : req.sha256;
    Waiter waiter{ticket, req.priority, std::move(req.on_progress), std::move(req.on_done), req.pin};
    {
        std::lock_guard lock(mu_);
        if (auto it = by_key_.find(key); it != by_key_.end()) {
            Job& j = *it->second;
            j.priority = std::max(j.priority, waiter.priority);
            j.waiters.push_back(std::move(waiter));
            return ticket;
        }
        auto job = std::make_shared<Job>();
        job->key = key;
        job->origin = req.url.origin();
        job->priority = req.priority;
        job->seq = ++seq_;
        job->req = std::move(req);
        job->req.on_done = nullptr;
        job->req.on_progress = nullptr;
        job->waiters.push_back(std::move(waiter));
        queue_.push_back(job);
        by_key_[key] = std::move(job);
    }
    cv_.notify_one();
    return ticket;
}

void Downloader::cancel(Ticket t) {
    std::function<void(const DownloadResult&)> done;
    {
        std::lock_guard lock(mu_);
        for (auto it = by_key_.begin(); it != by_key_.end(); ++it) {
            auto& job = it->second;
            auto w =
                std::find_if(job->waiters.begin(), job->waiters.end(), [&](const Waiter& x) { return x.ticket == t; });
            if (w == job->waiters.end()) continue;
            done = std::move(w->on_done);
            job->waiters.erase(w);
            if (job->waiters.empty()) {
                job->cancelled = true;
                if (!job->running) {
                    queue_.erase(std::remove(queue_.begin(), queue_.end(), job), queue_.end());
                    by_key_.erase(it);
                }
            }
            break;
        }
    }
    cv_.notify_all();  // wakes a job sleeping in backoff
    if (done) {
        DownloadResult r;
        r.ticket = t;
        r.status = DownloadStatus::Cancelled;
        done(r);
    }
}

void Downloader::cancel_all() {
    std::vector<Ticket> tickets;
    {
        std::lock_guard lock(mu_);
        for (const auto& [k, job] : by_key_) {
            for (const auto& w : job->waiters) tickets.push_back(w.ticket);
        }
    }
    for (Ticket t : tickets) cancel(t);
}

size_t Downloader::pending() const {
    std::lock_guard lock(mu_);
    return by_key_.size();
}

std::shared_ptr<Downloader::Job> Downloader::pick_locked() {
    auto best = queue_.end();
    for (auto it = queue_.begin(); it != queue_.end(); ++it) {
        const auto& j = **it;
        auto a = active_per_origin_.find(j.origin);
        if (a != active_per_origin_.end() && a->second >= opt_.per_origin) continue;
        if (best == queue_.end() || j.priority > (*best)->priority ||
            (j.priority == (*best)->priority && j.seq < (*best)->seq)) {
            best = it;
        }
    }
    if (best == queue_.end()) return nullptr;
    auto job = *best;
    queue_.erase(best);
    return job;
}

void Downloader::worker() {
    for (;;) {
        std::shared_ptr<Job> job;
        {
            std::unique_lock lock(mu_);
            cv_.wait(lock, [&] { return stopping_ || (job = pick_locked()) != nullptr; });
            if (!job) return;  // stopping
            job->running = true;
            ++active_per_origin_[job->origin];
        }
        DownloadResult r = run(*job);
        finish(job, std::move(r));
    }
}

void Downloader::finish(const std::shared_ptr<Job>& job, DownloadResult r) {
    std::vector<Waiter> waiters;
    {
        std::lock_guard lock(mu_);
        if (--active_per_origin_[job->origin] == 0) active_per_origin_.erase(job->origin);
        if (auto it = by_key_.find(job->key); it != by_key_.end() && it->second == job) by_key_.erase(it);
        waiters = std::move(job->waiters);
        job->waiters.clear();
    }
    cv_.notify_all();  // an origin slot is free
    for (auto& w : waiters) {
        if (r.ok() && w.pin) cache_.pin(r.sha256);
        r.ticket = w.ticket;
        if (w.on_done) w.on_done(r);
    }
}

bool Downloader::sleep_for(std::chrono::milliseconds d, const Job& job) {
    std::unique_lock lock(mu_);
    cv_.wait_for(lock, d, [&] { return stopping_ || job.cancelled.load(); });
    return !stopping_ && !job.cancelled.load();
}

DownloadResult Downloader::run(Job& job) {
    DownloadResult res;
    uint64_t limit = job.req.max_bytes ? std::min(job.req.max_bytes, opt_.max_bytes) : opt_.max_bytes;
    if (job.req.bytes) limit = std::min(job.req.bytes, limit);
    std::optional<AssetCache::Alias> alias;
    if (job.req.sha256.empty()) alias = cache_.alias(job.req.url.without_fragment());

    auto backoff = opt_.backoff;
    bool fresh_retry_used = false;
    for (int attempt = 0; attempt <= opt_.retries; ++attempt) {
        if (attempt > 0) {
            if (!sleep_for(backoff, job)) break;
            backoff = std::min(backoff * 2, std::chrono::milliseconds(8000));
        }
        if (job.cancelled) break;

        auto w = cache_.writer(job.req.sha256);
        if (!w) {
            res.status = DownloadStatus::CacheError;
            res.message = "cannot write to the cache";
            return res;
        }
        Url url = job.req.url;
        bool retry = false;
        for (int hop = 0;; ++hop) {
            if (hop > kMaxRedirects) {
                res.status = DownloadStatus::TooManyRedirects;
                return res;
            }
            HttpRequest hr;
            hr.url = url.without_fragment();
            hr.cancel = &job.cancelled;
            if (w->size() > 0) hr.headers.emplace_back("Range", "bytes=" + std::to_string(w->size()) + "-");
            if (alias && !alias->etag.empty() && w->size() == 0) hr.headers.emplace_back("If-None-Match", alias->etag);

            Sink sink(*this, job, *w, limit);
            const HttpResult out = transport_.fetch(hr, sink);
            res.http_status = sink.status;
            if (job.cancelled) {
                res.status = DownloadStatus::Cancelled;
                return res;
            }
            if (sink.too_large) {
                res.status = DownloadStatus::TooLarge;
                res.message = "larger than " + std::to_string(limit) + " bytes";
                return res;
            }
            if (sink.size_mismatch) {
                res.status = DownloadStatus::HashMismatch;
                res.message = "size " + std::to_string(sink.total) + " does not match the manifest's " +
                              std::to_string(job.req.bytes);
                return res;
            }
            if (sink.write_failed) {
                res.status = DownloadStatus::CacheError;
                res.message = "cache write failed";
                return res;
            }
            if (sink.status >= 300 && sink.status < 400 && sink.status != 304) {
                auto next = url.resolve(sink.location);
                if (sink.location.empty() || !next) {
                    res.status = DownloadStatus::HttpError;
                    res.message = "redirect without a valid Location";
                    return res;
                }
                if (!allowed(job, *next)) {
                    res.status = DownloadStatus::OriginNotAllowed;
                    res.message = "redirect to " + next->origin() + " is not allowed";
                    return res;
                }
                url = std::move(*next);
                continue;
            }
            if (sink.status == 304 && alias) {
                if (auto p = cache_.get(alias->hash)) {
                    res.status = DownloadStatus::Ok;
                    res.sha256 = alias->hash;
                    res.path = *p;
                    std::error_code ec;
                    res.bytes = std::filesystem::file_size(*p, ec);
                    res.from_cache = true;
                    return res;
                }
                alias.reset();  // evicted meanwhile: fetch it whole
                retry = true;
                break;
            }
            if (sink.range_mismatch || sink.status == 416) {
                w->restart();
                retry = true;
                break;
            }
            if (out.outcome == HttpOutcome::Network || sink.status == 0) {
                res.status = DownloadStatus::Network;
                res.message = out.message;
                retry = true;  // the partial stays; the next attempt resumes
                break;
            }
            if (sink.status == 404 || sink.status == 410) {
                res.status = DownloadStatus::NotFound;
                return res;
            }
            if (sink.status != 200 && sink.status != 206) {
                res.status = DownloadStatus::HttpError;
                res.message = "HTTP " + std::to_string(sink.status);
                if (sink.status >= 500 || sink.status == 429 || sink.status == 408) {
                    retry = true;
                    break;
                }
                return res;
            }
            if (out.outcome != HttpOutcome::Complete) {  // cancelled by the sink for another reason
                res.status = DownloadStatus::Network;
                retry = true;
                break;
            }
            if ((job.req.bytes && w->size() != job.req.bytes) || (sink.total && w->size() != sink.total)) {
                res.status = DownloadStatus::Network;  // short body: resume
                res.message = "connection closed early";
                retry = true;
                break;
            }
            const uint64_t size = w->size();
            const bool resumed = w->resumed_from() > 0;
            auto hex = w->commit();
            if (!hex) {
                if (!job.req.sha256.empty()) {
                    res.status = DownloadStatus::HashMismatch;
                    res.message = "sha256 does not match the manifest";
                    // A resumed file may have mixed two versions: one clean retry.
                    if (resumed && !fresh_retry_used) {
                        fresh_retry_used = true;
                        retry = true;
                        break;
                    }
                } else {
                    res.status = DownloadStatus::CacheError;
                }
                return res;
            }
            if (job.req.sha256.empty()) {
                cache_.set_alias(job.req.url.without_fragment(), {*hex, sink.etag});
            }
            auto path = cache_.get(*hex);
            res = DownloadResult{};
            res.http_status = sink.status;
            if (!path) {  // only if the file alone is over the cache cap
                res.status = DownloadStatus::CacheError;
                res.message = "the cache is too small for this file";
                return res;
            }
            res.sha256 = *hex;
            res.bytes = size;
            res.path = *path;
            return res;
        }
        if (!retry) break;
    }
    if (job.cancelled) res.status = DownloadStatus::Cancelled;
    return res;
}

}  // namespace webspace::core
