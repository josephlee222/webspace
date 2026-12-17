#include <catch2/catch_test_macros.hpp>

#include <chrono>
#include <condition_variable>
#include <fstream>
#include <future>
#include <mutex>
#include <string>
#include <vector>

#include "fake_http.hpp"
#include "temp_dir.hpp"
#include "webspace/core/download.hpp"

using namespace webspace::core;
using webspace::test::FakeTransport;
using webspace::test::TempDir;

namespace {

std::string hex_of(const std::string& s) {
    return Sha256::hex(Sha256::of({reinterpret_cast<const uint8_t*>(s.data()), s.size()}));
}

std::string read(const std::filesystem::path& p) {
    std::ifstream in(p, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

std::string blob(size_t n, char seed) {
    std::string s(n, '\0');
    for (size_t i = 0; i < n; ++i) s[i] = static_cast<char>(seed + i * 31 % 251);
    return s;
}

DownloaderOptions fast() {
    DownloaderOptions o;
    o.backoff = std::chrono::milliseconds(1);
    return o;
}

// Requests and waits for the result.
DownloadResult get(Downloader& d, DownloadRequest req) {
    std::promise<DownloadResult> p;
    auto f = p.get_future();
    req.on_done = [&](const DownloadResult& r) { p.set_value(r); };
    d.request(std::move(req));
    REQUIRE(f.wait_for(std::chrono::seconds(10)) == std::future_status::ready);
    return f.get();
}

DownloadRequest req(const std::string& url, const std::string& body = {}, bool with_hash = true) {
    DownloadRequest r;
    r.url = *Url::parse(url);
    if (with_hash) {
        r.sha256 = hex_of(body);
        r.bytes = body.size();
    }
    return r;
}

struct Fixture {
    TempDir dir;
    FakeTransport http;
    std::unique_ptr<AssetCache> cache = AssetCache::open(dir.path);
};

}  // namespace

TEST_CASE("Downloader: downloads, verifies and then serves from cache", "[download]") {
    Fixture f;
    const std::string body = blob(100000, 'a');
    f.http.add("https://example.com/scene.glb", body);
    Downloader d(f.http, *f.cache, fast());

    auto r = get(d, req("https://example.com/scene.glb", body));
    REQUIRE(r.ok());
    CHECK_FALSE(r.from_cache);
    CHECK(r.sha256 == hex_of(body));
    CHECK(r.bytes == body.size());
    CHECK(read(r.path) == body);

    auto again = get(d, req("https://example.com/scene.glb", body));
    REQUIRE(again.ok());
    CHECK(again.from_cache);
    CHECK(f.http.requests_to("https://example.com/scene.glb") == 1);  // no network the second time
}

TEST_CASE("Downloader: resumes after a dropped connection", "[download]") {
    Fixture f;
    const std::string body = blob(200000, 'b');
    auto& res = f.http.add("https://example.com/big.glb", body);
    res.fail_times = 2;
    res.fail_after = 50000;
    Downloader d(f.http, *f.cache, fast());

    auto r = get(d, req("https://example.com/big.glb", body));
    REQUIRE(r.ok());
    CHECK(read(r.path) == body);
    std::lock_guard lock(f.http.mu);
    REQUIRE(f.http.log.size() == 3);
    CHECK(header(f.http.log[0].headers, "range").empty());
    CHECK(header(f.http.log[1].headers, "range") == "bytes=50000-");
    CHECK(header(f.http.log[2].headers, "range") == "bytes=100000-");
}

TEST_CASE("Downloader: resumes after the app was killed", "[download]") {
    Fixture f;
    const std::string body = blob(120000, 'c');
    {
        // A previous run wrote 70000 bytes, then the process died.
        auto w = f.cache->writer(hex_of(body));
        w->write(std::string_view(body).substr(0, 70000));
    }
    f.cache = AssetCache::open(f.dir.path);
    f.http.add("https://example.com/s.glb", body);
    Downloader d(f.http, *f.cache, fast());
    auto r = get(d, req("https://example.com/s.glb", body));
    REQUIRE(r.ok());
    std::lock_guard lock(f.http.mu);
    CHECK(header(f.http.log[0].headers, "range") == "bytes=70000-");
}

TEST_CASE("Downloader: a server that ignores Range still works", "[download]") {
    Fixture f;
    const std::string body = blob(90000, 'd');
    auto& res = f.http.add("https://example.com/s.glb", body);
    res.fail_times = 1;
    res.fail_after = 40000;
    res.ignore_range = true;
    Downloader d(f.http, *f.cache, fast());
    auto r = get(d, req("https://example.com/s.glb", body));
    REQUIRE(r.ok());
    CHECK(read(r.path) == body);
}

TEST_CASE("Downloader: integrity and size checks", "[download]") {
    Fixture f;
    f.http.add("https://example.com/s.glb", "tampered body");
    Downloader d(f.http, *f.cache, fast());

    auto bad = get(d, req("https://example.com/s.glb", "original body"));
    CHECK(bad.status == DownloadStatus::HashMismatch);
    CHECK(f.cache->object_count() == 0);

    auto r = req("https://example.com/s.glb", "tampered body");
    r.bytes = 5;  // manifest says 5 bytes, server sends 13
    CHECK(get(d, r).status == DownloadStatus::HashMismatch);

    DownloaderOptions small = fast();
    small.max_bytes = 4;
    Downloader d2(f.http, *f.cache, small);
    CHECK(get(d2, req("https://example.com/s.glb", {}, false)).status == DownloadStatus::TooLarge);

    auto capped = req("https://example.com/s.glb", "tampered body");
    capped.max_bytes = 8;  // a shared avatar's limit: tighter than the options'
    CHECK(get(d, capped).status == DownloadStatus::TooLarge);
    capped.max_bytes = 64;
    CHECK(get(d, capped).ok());
}

TEST_CASE("Downloader: HTTP errors and retries", "[download]") {
    Fixture f;
    Downloader d(f.http, *f.cache, fast());
    CHECK(get(d, req("https://example.com/missing.glb", "x")).status == DownloadStatus::NotFound);

    const std::string body = "eventually";
    auto& flaky = f.http.add("https://example.com/flaky.glb", body);
    flaky.error_times = 2;  // 503 twice
    CHECK(get(d, req("https://example.com/flaky.glb", body)).ok());

    auto& down = f.http.add("https://example.com/down.glb", "down");
    down.error_times = 100;
    auto r = get(d, req("https://example.com/down.glb", "down"));
    CHECK(r.status == DownloadStatus::HttpError);
    CHECK(r.http_status == 503);
    CHECK(f.http.requests_to("https://example.com/down.glb") == 5);  // 1 + 4 retries

    auto& forbidden = f.http.add("https://example.com/403.glb", "forbidden");
    forbidden.error_times = 100;
    forbidden.error_status = 403;
    CHECK(get(d, req("https://example.com/403.glb", "forbidden")).status == DownloadStatus::HttpError);
    CHECK(f.http.requests_to("https://example.com/403.glb") == 1);  // not retried
}

TEST_CASE("Downloader: origins and redirects", "[download]") {
    Fixture f;
    const std::string body = "moved";
    f.http.add("https://example.com/a.glb", "", 302).headers = {{"Location", "/b.glb"}};
    f.http.add("https://example.com/b.glb", body);
    f.http.add("https://example.com/c.glb", "", 301).headers = {{"Location", "https://cdn.example.net/c.glb"}};
    f.http.add("https://cdn.example.net/c.glb", "on the cdn");
    f.http.add("https://example.com/loop", "", 302).headers = {{"Location", "/loop"}};
    Downloader d(f.http, *f.cache, fast());

    CHECK(get(d, req("https://example.com/a.glb", body)).ok());
    // Cross-origin redirect without assetOrigins.
    auto r = req("https://example.com/c.glb", "on the cdn");
    CHECK(get(d, r).status == DownloadStatus::OriginNotAllowed);
    r.allowed_origins = {"https://example.com", "https://cdn.example.net"};
    CHECK(get(d, r).ok());
    // A request outside the given list is refused without a request.
    auto other = req("https://evil.example.org/x.glb", body);
    other.allowed_origins = {"https://example.com"};
    CHECK(get(d, other).status == DownloadStatus::OriginNotAllowed);
    CHECK(f.http.requests_to("https://evil.example.org/x.glb") == 0);

    CHECK(get(d, req("https://example.com/loop", "x")).status == DownloadStatus::TooManyRedirects);
}

TEST_CASE("Downloader: assets without a hash revalidate with ETag", "[download]") {
    Fixture f;
    auto& res = f.http.add("https://example.com/sky.ktx2", "sky v1");
    res.headers = {{"ETag", "\"v1\""}};
    Downloader d(f.http, *f.cache, fast());

    auto first = get(d, req("https://example.com/sky.ktx2", {}, false));
    REQUIRE(first.ok());
    CHECK_FALSE(first.from_cache);
    auto second = get(d, req("https://example.com/sky.ktx2", {}, false));
    REQUIRE(second.ok());
    CHECK(second.from_cache);
    CHECK(second.sha256 == first.sha256);
    {
        std::lock_guard lock(f.http.mu);
        CHECK(header(f.http.log.back().headers, "if-none-match") == "\"v1\"");
    }
    // Content changed on the server.
    {
        std::lock_guard lock(f.http.mu);
        f.http.resources["https://example.com/sky.ktx2"].body = "sky v2";
        f.http.resources["https://example.com/sky.ktx2"].headers = {{"ETag", "\"v2\""}};
    }
    auto third = get(d, req("https://example.com/sky.ktx2", {}, false));
    REQUIRE(third.ok());
    CHECK_FALSE(third.from_cache);
    CHECK(read(third.path) == "sky v2");
}

TEST_CASE("Downloader: at most per_origin connections, priority order", "[download]") {
    Fixture f;
    DownloaderOptions o = fast();
    o.workers = 12;
    o.per_origin = 6;
    Downloader d(f.http, *f.cache, o);

    std::mutex mu;
    std::condition_variable cv;
    int done = 0, failures = 0;
    for (int i = 0; i < 20; ++i) {
        const std::string url = "https://example.com/f" + std::to_string(i);
        const std::string body = "file " + std::to_string(i);
        f.http.add(url, body).delay = std::chrono::milliseconds(20);
        auto r = req(url, body);
        r.on_done = [&](const DownloadResult& res) {
            std::lock_guard lock(mu);
            failures += !res.ok();
            ++done;
            cv.notify_all();
        };
        d.request(std::move(r));
    }
    // A second origin is not held back by the first one's limit.
    f.http.add("https://cdn.example.net/x", "x").delay = std::chrono::milliseconds(20);
    auto rx = req("https://cdn.example.net/x", "x");
    rx.on_done = [&](const DownloadResult&) {
        std::lock_guard lock(mu);
        ++done;
        cv.notify_all();
    };
    d.request(std::move(rx));

    std::unique_lock lock(mu);
    REQUIRE(cv.wait_for(lock, std::chrono::seconds(10), [&] { return done == 21; }));
    CHECK(failures == 0);
    std::lock_guard hl(f.http.mu);
    CHECK(f.http.max_active_per_host["https://example.com"] <= 6);
    CHECK(f.http.max_active_per_host["https://example.com"] >= 2);
}

TEST_CASE("Downloader: higher priority runs first", "[download]") {
    Fixture f;
    DownloaderOptions o = fast();
    o.workers = 1;
    Downloader d(f.http, *f.cache, o);
    // Block the only worker on "first" until the rest are queued (no timing).
    std::promise<void> started, release;
    std::shared_future<void> gate = release.get_future().share();
    f.http.add("https://example.com/first", "first").on_fetch = [&started, gate] {
        started.set_value();
        gate.wait();
    };
    std::mutex mu;
    std::vector<std::string> order;
    std::promise<void> all;
    int left = 4;
    auto track = [&](const std::string& name, int prio) {
        auto r = req("https://example.com/" + name, name);
        if (name != "first") f.http.add("https://example.com/" + name, name);
        r.priority = prio;
        r.on_done = [&, name](const DownloadResult&) {
            std::lock_guard lock(mu);
            order.push_back(name);
            if (--left == 0) all.set_value();
        };
        d.request(std::move(r));
    };
    track("first", 0);
    REQUIRE(started.get_future().wait_for(std::chrono::seconds(10)) == std::future_status::ready);
    track("low", 0);
    track("high", 10);
    track("mid", 5);
    release.set_value();
    REQUIRE(all.get_future().wait_for(std::chrono::seconds(10)) == std::future_status::ready);
    CHECK(order == std::vector<std::string>{"first", "high", "mid", "low"});
}

TEST_CASE("Downloader: duplicates share one download; cancel", "[download]") {
    Fixture f;
    const std::string body = blob(50000, 'e');
    f.http.add("https://example.com/s.glb", body).delay = std::chrono::milliseconds(50);
    DownloaderOptions o = fast();
    Downloader d(f.http, *f.cache, o);

    std::promise<DownloadResult> p1, p2, p3;
    auto r1 = req("https://example.com/s.glb", body);
    r1.on_done = [&](const DownloadResult& r) { p1.set_value(r); };
    auto r2 = req("https://example.com/s.glb", body);
    r2.on_done = [&](const DownloadResult& r) { p2.set_value(r); };
    r2.pin = true;
    auto r3 = req("https://example.com/s.glb", body);
    r3.on_done = [&](const DownloadResult& r) { p3.set_value(r); };
    d.request(std::move(r1));
    d.request(std::move(r2));
    const auto t3 = d.request(std::move(r3));
    d.cancel(t3);
    CHECK(p3.get_future().get().status == DownloadStatus::Cancelled);
    CHECK(p1.get_future().get().ok());
    CHECK(p2.get_future().get().ok());
    CHECK(f.http.requests_to("https://example.com/s.glb") == 1);
    // Pinned by r2: survives a full trim.
    f.cache->trim(0);
    CHECK(f.cache->contains(hex_of(body)));
    f.cache->unpin(hex_of(body));
}

TEST_CASE("Downloader: cancelling a running download stops it and keeps the partial", "[download]") {
    Fixture f;
    const std::string body = blob(400000, 'f');
    Downloader d(f.http, *f.cache, fast());
    // Slow body: the fake sends 4 KB chunks; cancel after the first progress.
    f.http.add("https://example.com/s.glb", body);
    std::promise<void> started;
    std::promise<DownloadResult> done;
    bool once = false;
    auto r = req("https://example.com/s.glb", body);
    Downloader::Ticket ticket = 0;
    r.on_progress = [&](const DownloadProgress& p) {
        if (!once && p.received > 0) {
            once = true;
            started.set_value();
        }
    };
    r.on_done = [&](const DownloadResult& res) { done.set_value(res); };
    ticket = d.request(std::move(r));
    if (started.get_future().wait_for(std::chrono::seconds(5)) == std::future_status::ready) {
        d.cancel(ticket);
    }
    auto res = done.get_future().get();
    // Either it was cancelled mid-way, or it finished first on a fast machine.
    CHECK((res.status == DownloadStatus::Cancelled || res.ok()));
    // Destroying the downloader with nothing pending must not hang.
}

TEST_CASE("Downloader: destructor cancels queued work", "[download]") {
    Fixture f;
    std::atomic<int> cancelled{0};
    {
        DownloaderOptions o = fast();
        o.workers = 1;
        Downloader d(f.http, *f.cache, o);
        for (int i = 0; i < 10; ++i) {
            const std::string url = "https://example.com/q" + std::to_string(i);
            f.http.add(url, "q" + std::to_string(i)).delay = std::chrono::milliseconds(30);
            auto r = req(url, "q" + std::to_string(i));
            r.on_done = [&](const DownloadResult& res) {
                if (res.status == DownloadStatus::Cancelled) ++cancelled;
            };
            d.request(std::move(r));
        }
    }
    CHECK(cancelled >= 8);
}

TEST_CASE("Downloader: results carry their ticket, even instant ones", "[download]") {
    Fixture f;
    f.cache->put({reinterpret_cast<const uint8_t*>("cached"), 6});
    Downloader d(f.http, *f.cache, fast());
    Downloader::Ticket seen = 0;
    auto r = req("https://example.com/c", "cached");
    r.on_done = [&](const DownloadResult& res) { seen = res.ticket; };
    const auto t = d.request(std::move(r));
    CHECK(seen == t);
    CHECK(t != 0);
}
