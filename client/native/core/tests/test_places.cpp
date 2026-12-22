#include <catch2/catch_test_macros.hpp>

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>

#include "temp_dir.hpp"
#include "webspace/core/places.hpp"

using webspace::core::FilePlacesStorage;
using webspace::core::Places;
using webspace::core::PlacesSaver;

namespace {

std::string slurp(const std::filesystem::path& p) {
    std::ifstream in(p, std::ios::binary);
    return {std::istreambuf_iterator<char>(in), {}};
}

void spit(const std::filesystem::path& p, const std::string& text) {
    std::filesystem::create_directories(p.parent_path());
    std::ofstream(p, std::ios::binary) << text;
}

}  // namespace

TEST_CASE("history has one entry per address without its spawn, most recent first") {
    Places p;
    p.visit("https://a.example/plaza#lobby", "Plaza", "", 100);
    p.visit("https://b.example/gallery", "Gallery", "", 200);
    p.visit("https://a.example/plaza#fountain", "", "thumbs/a.png", 300);
    REQUIRE(p.history().size() == 2);
    CHECK(p.history()[0].address == "https://a.example/plaza");
    CHECK(p.history()[0].title == "Plaza");  // an empty title keeps the old one
    CHECK(p.history()[0].thumbnail == "thumbs/a.png");
    CHECK(p.history()[0].visits == 2);
    CHECK(p.history()[0].last_visit == 300);
    CHECK(p.history()[1].address == "https://b.example/gallery");
}

TEST_CASE("history is capped at 500 and reports dropped thumbnails") {
    Places p;
    for (int i = 0; i < 520; ++i) {
        p.visit("https://s.example/" + std::to_string(i), "S", "t/" + std::to_string(i), i);
    }
    CHECK(p.history().size() == Places::kHistoryCap);
    CHECK(p.history().front().address == "https://s.example/519");
    CHECK(p.history().back().address == "https://s.example/20");
    auto orphans = p.take_orphan_thumbnails();
    CHECK(orphans.size() == 20);
    CHECK(orphans.front() == "t/0");
    CHECK(p.take_orphan_thumbnails().empty());
}

TEST_CASE("removing and clearing history orphans thumbnails") {
    Places p;
    p.visit("https://a/x", "X", "t/x", 1);
    p.visit("https://a/y", "Y", "t/y", 2);
    CHECK(p.remove_history("https://a/x#spawn"));
    CHECK_FALSE(p.remove_history("https://a/x"));
    p.clear_history();
    CHECK(p.history().empty());
    auto orphans = p.take_orphan_thumbnails();
    CHECK(orphans == std::vector<std::string>{"t/x", "t/y"});
}

TEST_CASE("bookmarks keep the spawn, refuse duplicates and keep their order") {
    Places p;
    CHECK(p.add_bookmark("https://a/plaza#lobby", "Plaza lobby", 1));
    CHECK(p.add_bookmark("https://a/plaza", "Plaza", 2));  // another spawn is another bookmark
    CHECK_FALSE(p.add_bookmark("https://a/plaza#lobby", "Again", 3));
    CHECK(p.add_bookmark("https://g/gallery", "Gallery", 4));
    CHECK(p.bookmark_index("https://a/plaza#lobby") == 0);
    CHECK(p.move_bookmark(2, 0));
    CHECK(p.bookmarks()[0].title == "Gallery");
    CHECK(p.rename_bookmark("https://g/gallery", "Art"));
    CHECK(p.bookmarks()[0].title == "Art");
    CHECK(p.remove_bookmark("https://a/plaza"));
    CHECK(p.bookmarks().size() == 2);
    CHECK_FALSE(p.move_bookmark(0, 5));
}

TEST_CASE("suggestions put bookmarks first, then often visited history, one row per address") {
    Places p;
    p.visit("https://a/plaza", "Plaza", "", 10);
    p.visit("https://c/city", "City", "", 20);
    p.visit("https://a/plaza", "Plaza", "", 30);
    p.visit("https://p/park", "Park", "", 40);
    p.add_bookmark("https://p/park#gate", "Park gate", 1);
    auto s = p.suggest("", 10);
    REQUIRE(s.size() == 3);  // the park bookmark stands for its history entry
    CHECK(s[0].bookmark);
    CHECK(s[0].address == "https://p/park#gate");
    CHECK(s[1].address == "https://a/plaza");  // two visits
    CHECK(s[2].address == "https://c/city");
    CHECK(p.suggest("", 2).size() == 2);
    CHECK(p.suggest("CITY", 10).size() == 1);    // case-insensitive
    CHECK(p.suggest("city plaza", 10).empty());  // every word must match
    CHECK(p.search_history("a/", 1).size() == 1);
}

TEST_CASE("places round-trip through JSON") {
    Places p;
    p.visit("https://a/plaza#x", "Plaza \"quoted\"", "t/a.png", 5);
    p.add_bookmark("https://a/plaza#x", "Pläza ☃", 6);
    Places q;
    REQUIRE(q.from_json(p.to_json()));
    REQUIRE(q.history().size() == 1);
    CHECK(q.history()[0].title == "Plaza \"quoted\"");
    CHECK(q.history()[0].thumbnail == "t/a.png");
    CHECK(q.bookmarks()[0].title == "Pläza ☃");
    CHECK(q.to_json() == p.to_json());
}

TEST_CASE("a corrupt file falls back to empty and keeps a .bak") {
    webspace::test::TempDir dir;
    auto file = dir.path / "places.json";
    spit(file, "{\"version\": 1, \"history\": [ oops");
    FilePlacesStorage storage(file);
    Places p;
    CHECK(p.load(storage) == Places::Loaded::Corrupt);
    CHECK(p.history().empty());
    CHECK(p.can_save());
    CHECK(slurp(dir.path / "places.json.bak") == "{\"version\": 1, \"history\": [ oops");
    CHECK(p.load(storage) == Places::Loaded::Corrupt);  // still unreadable: the .bak is refreshed, not lost
    p.visit("https://a/x", "X", "", 1);
    CHECK(storage.write(p.to_json()));
    Places again;
    CHECK(again.load(storage) == Places::Loaded::Ok);
    CHECK(again.history().size() == 1);
}

TEST_CASE("a missing file is a fresh start; a newer app's file is never saved over") {
    webspace::test::TempDir dir;
    FilePlacesStorage storage(dir.path / "places.json");
    Places p;
    CHECK(p.load(storage) == Places::Loaded::Fresh);
    spit(dir.path / "places.json", "{\"version\": 99, \"history\": []}");
    CHECK(p.load(storage) == Places::Loaded::TooNew);
    CHECK_FALSE(p.can_save());
    CHECK_FALSE(std::filesystem::exists(dir.path / "places.json.bak"));
}

TEST_CASE("bad entries in a readable file are skipped") {
    Places p;
    REQUIRE(p.from_json(R"({"version":1,"history":[{"title":"no address"},5,{"address":"https://a/b#c","visits":0}],
                          "bookmarks":[{"address":""},{"address":"https://a/b","title":7}]})"));
    REQUIRE(p.history().size() == 1);
    CHECK(p.history()[0].address == "https://a/b");
    CHECK(p.history()[0].visits == 1);
    REQUIRE(p.bookmarks().size() == 1);
    CHECK(p.bookmarks()[0].title.empty());
    CHECK_FALSE(p.from_json(R"({"history":[]})"));
    CHECK_FALSE(p.from_json(R"({"version":1,"history":{}})"));
}

TEST_CASE("500 entries load in under 5 ms") {
    webspace::test::TempDir dir;
    FilePlacesStorage storage(dir.path / "places.json");
    Places p;
    for (int i = 0; i < 500; ++i) {
        p.visit("https://server-" + std::to_string(i % 40) + ".example.org/space/" + std::to_string(i),
                "A space with a reasonably long title " + std::to_string(i),
                "user://places/thumbs/" + std::to_string(i) + ".png", 1700000000 + i);
    }
    for (int i = 0; i < 50; ++i) p.add_bookmark("https://b.example/" + std::to_string(i) + "#spawn", "Bookmark", i);
    REQUIRE(storage.write(p.to_json()));
    // Best of three: the first open can include a one-off file scan (Windows
    // Defender on CI runners), which is not what this budget is about.
    double ms = 1e9;
    for (int run = 0; run < 3; ++run) {
        Places q;
        auto t0 = std::chrono::steady_clock::now();
        REQUIRE(q.load(storage) == Places::Loaded::Ok);
        ms = std::min(ms, std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count());
        CHECK(q.history().size() == 500);
    }
    WARN("500 entries loaded in " << ms << " ms");
    CHECK(ms < 5.0);
}

TEST_CASE("the saver writes on its own thread and keeps only the newest text") {
    webspace::test::TempDir dir;
    auto storage = std::make_shared<FilePlacesStorage>(dir.path / "sub" / "places.json");
    {
        PlacesSaver saver(storage);
        for (int i = 0; i < 100; ++i) saver.submit("{\"version\":1,\"n\":" + std::to_string(i) + "}");
        CHECK(saver.flush());
        CHECK(saver.writes() <= 100);
        CHECK(slurp(dir.path / "sub" / "places.json") == "{\"version\":1,\"n\":99}");
        saver.submit("{\"version\":1,\"n\":\"last\"}");
    }  // the destructor finishes the pending write
    CHECK(slurp(dir.path / "sub" / "places.json") == "{\"version\":1,\"n\":\"last\"}");
    CHECK_FALSE(std::filesystem::exists(dir.path / "sub" / "places.json.tmp"));

    PlacesSaver at_once(storage, false);
    at_once.submit("{\"version\":1}");
    CHECK(slurp(dir.path / "sub" / "places.json") == "{\"version\":1}");  // no flush needed
    CHECK(at_once.flush());
    CHECK(at_once.writes() == 1);
}
