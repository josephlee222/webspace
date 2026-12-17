#pragma once
// Downloader: fetches space assets into the AssetCache (plan M2.4).
//
// - Cache first: an asset with a known sha256 that is already cached never
//   touches the network.
// - Priority queue: higher priority first, then first come first served.
// - At most `per_origin` connections per origin (6, as browsers) and
//   `workers` in total.
// - Retries network errors, 5xx and 429 with exponential backoff, resuming
//   from the partial file with a Range request.
// - Follows up to 5 redirects itself; every hop must be on an allowed origin.
// - Verifies size and hash before anything enters the cache.
// - The same asset requested twice while in flight is downloaded once.
//
// Callbacks run on worker threads; the bindings move them to the main thread.

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "webspace/core/cache.hpp"
#include "webspace/core/http.hpp"
#include "webspace/core/url.hpp"

namespace webspace::core {

enum class DownloadStatus {
    Ok,
    Cancelled,
    OriginNotAllowed,
    NotFound,      // 404 or 410
    HttpError,     // any other non-success status
    Network,       // retries exhausted
    TooLarge,      // over the expected size or the limit
    HashMismatch,  // the body did not match the manifest's sha256
    CacheError,    // could not write the cache
    TooManyRedirects,
};

const char* to_string(DownloadStatus s);

struct DownloadProgress {
    uint64_t ticket = 0;    // the request's ticket
    uint64_t received = 0;  // including resumed bytes
    uint64_t total = 0;     // 0 when unknown
};

struct DownloadResult {
    uint64_t ticket = 0;  // the request's ticket (set even for instant results)
    DownloadStatus status = DownloadStatus::Ok;
    int http_status = 0;
    std::string sha256;          // set on Ok
    std::filesystem::path path;  // the cached file, set on Ok
    uint64_t bytes = 0;
    bool from_cache = false;
    std::string message;
    bool ok() const { return status == DownloadStatus::Ok; }
};

struct DownloadRequest {
    Url url;
    std::string sha256;  // expected; empty when the manifest gives none
    uint64_t bytes = 0;  // expected size; 0 when unknown
    int priority = 0;    // higher first
    // Origins (Url::origin()) the asset and its redirects may use. Empty
    // allows only the request URL's own origin.
    std::vector<std::string> allowed_origins;
    // Pin the object in the cache before on_done; the caller unpins.
    bool pin = false;
    // A tighter size limit than DownloaderOptions::max_bytes for this one
    // when the size is unknown (an avatar someone else shared); 0: none.
    uint64_t max_bytes = 0;
    std::function<void(const DownloadProgress&)> on_progress;  // may be empty
    std::function<void(const DownloadResult&)> on_done;
};

struct DownloaderOptions {
    int workers = 8;
    int per_origin = 6;
    int retries = 4;                         // after the first attempt
    std::chrono::milliseconds backoff{250};  // doubles each retry, capped at 8 s
    uint64_t max_bytes = 500ull << 20;       // spec: 500 MB scene limit
    uint64_t progress_step = 256 << 10;      // report progress every 256 KB
};

class Downloader {
public:
    using Ticket = uint64_t;

    Downloader(HttpTransport& transport, AssetCache& cache, DownloaderOptions options = {});
    ~Downloader();  // cancels everything and joins the workers
    Downloader(const Downloader&) = delete;
    Downloader& operator=(const Downloader&) = delete;

    // Queues a download. on_done is always called exactly once, possibly
    // before request() returns (cache hit or a refused origin).
    Ticket request(DownloadRequest req);
    // Cancels one request; its on_done gets Cancelled. A shared download
    // keeps going while another request still wants it.
    void cancel(Ticket t);
    void cancel_all();

    size_t pending() const;  // queued + running jobs

private:
    struct Waiter {
        Ticket ticket;
        int priority;
        std::function<void(const DownloadProgress&)> on_progress;
        std::function<void(const DownloadResult&)> on_done;
        bool pin;
    };
    struct Job {
        std::string key;  // sha256, or the URL when there is none
        DownloadRequest req;
        std::vector<Waiter> waiters;
        uint64_t seq = 0;
        int priority = 0;
        bool running = false;
        std::atomic<bool> cancelled{false};
        std::string origin;
    };
    class Sink;

    void worker();
    std::shared_ptr<Job> pick_locked();
    DownloadResult run(Job& job);
    bool allowed(const Job& job, const Url& u) const;
    void finish(const std::shared_ptr<Job>& job, DownloadResult r);
    bool sleep_for(std::chrono::milliseconds d, const Job& job);

    HttpTransport& transport_;
    AssetCache& cache_;
    DownloaderOptions opt_;

    mutable std::mutex mu_;
    std::condition_variable cv_;
    std::vector<std::shared_ptr<Job>> queue_;             // not running
    std::map<std::string, std::shared_ptr<Job>> by_key_;  // queued or running
    std::map<std::string, int> active_per_origin_;
    uint64_t next_ticket_ = 1;
    uint64_t seq_ = 0;
    bool stopping_ = false;
    std::vector<std::thread> threads_;
};

}  // namespace webspace::core
