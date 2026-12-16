#include <catch2/catch_test_macros.hpp>

#include <atomic>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

#include "temp_dir.hpp"
#include "webspace/core/cache.hpp"

using namespace webspace::core;
using webspace::test::TempDir;
namespace fs = std::filesystem;

namespace {

std::span<const uint8_t> bytes(const std::string& s) {
    return {reinterpret_cast<const uint8_t*>(s.data()), s.size()};
}

std::string hex_of(const std::string& s) {
    return Sha256::hex(Sha256::of(bytes(s)));
}

std::string read(const fs::path& p) {
    std::ifstream in(p, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

}  // namespace

TEST_CASE("AssetCache: put, get, contains", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path);
    REQUIRE(c);
    const std::string data = "hello scene";
    auto h = c->put(bytes(data));
    REQUIRE(h);
    CHECK(*h == hex_of(data));
    CHECK(c->contains(*h));
    auto p = c->get(*h);
    REQUIRE(p);
    CHECK(read(*p) == data);
    CHECK(p->parent_path().filename() == h->substr(0, 2));
    CHECK(c->total_bytes() == data.size());
    CHECK(c->object_count() == 1);

    // Same content again is stored once.
    CHECK(c->put(bytes(data)) == h);
    CHECK(c->object_count() == 1);

    // Upper-case lookups work.
    std::string upper = *h;
    for (auto& ch : upper) ch = static_cast<char>(std::toupper(ch));
    CHECK(c->contains(upper));
    CHECK_FALSE(c->get(std::string(64, '0')));
}

TEST_CASE("AssetCache: a wrong hash is never stored", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path);
    const std::string data = "tampered";
    CHECK_FALSE(c->put(bytes(data), hex_of("original")));
    CHECK(c->object_count() == 0);
    CHECK(c->partial_bytes(hex_of("original")) == 0);  // the bad partial is gone
    CHECK_FALSE(c->writer("not-hex"));
}

TEST_CASE("AssetCache: an interrupted download resumes", "[cache]") {
    TempDir d;
    const std::string data(300000, 'x');
    const std::string h = hex_of(data + "!");
    {
        auto c = AssetCache::open(d.path);
        auto w = c->writer(h);
        REQUIRE(w);
        CHECK(w->resumed_from() == 0);
        REQUIRE(w->write(bytes(data.substr(0, 100000))));
        // Writer dropped without commit: the app was killed mid-download.
    }
    auto c = AssetCache::open(d.path);  // a new run
    CHECK(c->partial_bytes(h) == 100000);
    auto w = c->writer(h);
    REQUIRE(w);
    CHECK(w->resumed_from() == 100000);
    REQUIRE(w->write(bytes(data.substr(100000) + "!")));
    auto got = w->commit();
    REQUIRE(got);
    CHECK(*got == h);
    CHECK(c->partial_bytes(h) == 0);
    CHECK(read(*c->get(h)) == data + "!");
}

TEST_CASE("AssetCache: restart when the server ignores Range", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path);
    const std::string data = "full body";
    {
        auto w = c->writer(hex_of(data));
        w->write(bytes(std::string("full")));
    }
    auto w = c->writer(hex_of(data));
    CHECK(w->resumed_from() == 4);
    REQUIRE(w->restart());
    CHECK(w->size() == 0);
    w->write(bytes(data));
    CHECK(w->commit() == hex_of(data));
}

TEST_CASE("AssetCache: a writer without a hash leaves nothing behind", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path);
    {
        auto w = c->writer();
        w->write(bytes(std::string("partial")));
    }
    size_t files = 0;
    for ([[maybe_unused]] auto& e : fs::directory_iterator(d.path / "partial")) ++files;
    CHECK(files == 0);
}

TEST_CASE("AssetCache: LRU eviction respects pins", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path, 250);
    const std::string a(100, 'a'), b(100, 'b'), e(100, 'e');
    auto ha = *c->put(bytes(a));
    auto hb = *c->put(bytes(b));
    CHECK(c->get(ha));  // a is now more recent than b
    auto he = *c->put(bytes(e));
    CHECK(c->contains(ha));
    CHECK_FALSE(c->contains(hb));  // least recently used
    CHECK(c->contains(he));
    CHECK(c->total_bytes() == 200);

    c->pin(ha);
    c->trim(0);
    CHECK(c->contains(ha));  // pinned survives even a full trim
    CHECK_FALSE(c->contains(he));
    c->unpin(ha);
    c->trim(0);
    CHECK(c->object_count() == 0);
    CHECK(c->total_bytes() == 0);
}

TEST_CASE("AssetCache: recovery from corrupt files", "[cache]") {
    TempDir d;
    std::string ha, hb;
    {
        auto c = AssetCache::open(d.path);
        ha = *c->put(bytes(std::string("alpha content")));
        hb = *c->put(bytes(std::string("beta content")));
    }
    // Damage: truncate one object, add strays, an empty object and a stale tmp.
    fs::resize_file(d.path / "objects" / ha.substr(0, 2) / ha, 3);
    std::ofstream(d.path / "objects" / "zz-not-an-object") << "x";
    const std::string empty_hex = hex_of("");
    fs::create_directories(d.path / "objects" / empty_hex.substr(0, 2));
    std::ofstream(d.path / "objects" / empty_hex.substr(0, 2) / empty_hex);
    std::ofstream(d.path / "partial" / "tmp-1") << "leftover";
    std::ofstream(d.path / "partial" / "junk.part") << "x";

    auto c = AssetCache::open(d.path);
    CHECK_FALSE(fs::exists(d.path / "objects" / "zz-not-an-object"));
    CHECK_FALSE(fs::exists(d.path / "objects" / empty_hex.substr(0, 2) / empty_hex));
    CHECK_FALSE(fs::exists(d.path / "partial" / "tmp-1"));
    CHECK_FALSE(fs::exists(d.path / "partial" / "junk.part"));
    // Truncated after the scan: the size check in get() would catch it on a
    // later run; here the scan read the new size, so verify() catches it.
    CHECK_FALSE(c->verify(ha));
    CHECK_FALSE(c->contains(ha));
    CHECK(c->verify(hb));

    // A file changed while the cache is open is caught by get().
    fs::resize_file(d.path / "objects" / hb.substr(0, 2) / hb, 1);
    CHECK_FALSE(c->get(hb));
    CHECK(c->object_count() == 0);
}

TEST_CASE("AssetCache: reopen keeps objects and LRU order", "[cache]") {
    TempDir d;
    std::string h1, h2;
    {
        auto c = AssetCache::open(d.path);
        h1 = *c->put(bytes(std::string(100, '1')));
        h2 = *c->put(bytes(std::string(100, '2')));
        // Make h1 clearly older on disk.
        fs::last_write_time(d.path / "objects" / h1.substr(0, 2) / h1,
                            fs::file_time_type::clock::now() - std::chrono::hours(1));
    }
    auto c = AssetCache::open(d.path, 150);  // smaller cap: evicts the oldest
    CHECK_FALSE(c->contains(h1));
    CHECK(c->contains(h2));
}

TEST_CASE("AssetCache: URL aliases for assets without a hash", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path);
    const std::string url = "https://example.com/sky.ktx2";
    CHECK_FALSE(c->alias(url));
    auto h = *c->put(bytes(std::string("sky")));
    c->set_alias(url, {h, "\"v1\""});
    auto a = c->alias(url);
    REQUIRE(a);
    CHECK(a->hash == h);
    CHECK(a->etag == "\"v1\"");
    c->remove(h);
    CHECK_FALSE(c->alias(url));  // pointing at an evicted object is a miss
}

TEST_CASE("AssetCache: concurrent writers", "[cache]") {
    TempDir d;
    auto c = AssetCache::open(d.path, 1 << 20);
    std::vector<std::thread> threads;
    std::atomic<int> failures{0};  // Catch2 assertions are not thread-safe
    for (int t = 0; t < 8; ++t) {
        threads.emplace_back([&, t] {
            for (int i = 0; i < 20; ++i) {
                const std::string data = "t" + std::to_string(t) + "-" + std::to_string(i % 10);
                auto h = c->put(bytes(data), hex_of(data));
                if (!h || !c->get(*h)) ++failures;
            }
        });
    }
    for (auto& th : threads) th.join();
    CHECK(failures == 0);
    CHECK(c->object_count() == 80);
}
