#include <catch2/catch_test_macros.hpp>

#include <string>

#include "fake_http.hpp"
#include "webspace/core/navigator.hpp"

using namespace webspace::core;
using webspace::test::FakeTransport;

namespace {

const char* kPlaza = R"({"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb"},"spawn":"lobby"})";

void serve_manifest(FakeTransport& http, const std::string& url, const std::string& body = kPlaza,
                    const std::string& content_location = {}) {
    auto& r = http.add(url, body);
    r.headers = {{"Content-Type", "application/webspace+json"}};
    if (!content_location.empty()) r.headers.emplace_back("Content-Location", content_location);
}

void serve_html(FakeTransport& http, const std::string& url, const std::string& html) {
    http.add(url, html).headers = {{"Content-Type", "text/html; charset=utf-8"}};
}

}  // namespace

TEST_CASE("Navigator: wsd-style content negotiation with Content-Location", "[navigator]") {
    FakeTransport http;
    serve_manifest(http, "http://192.168.1.20:8080/plaza", kPlaza, "/plaza/space.json");
    Navigator nav(http);
    auto r = nav.resolve("192.168.1.20:8080/plaza#fountain");
    REQUIRE(r.ok());
    CHECK(r.fragment == "fountain");
    CHECK(r.manifest->title == "Plaza");
    // Relative to /plaza/space.json, not /plaza.
    CHECK(r.manifest->scene.url.str() == "http://192.168.1.20:8080/plaza/scene.glb");
    CHECK(r.requested->str() == "http://192.168.1.20:8080/plaza#fountain");
    std::lock_guard lock(http.mu);
    CHECK(header(http.log[0].headers, "accept").starts_with("application/webspace+json"));
}

TEST_CASE("Navigator: Content-Location on another origin is ignored", "[navigator]") {
    FakeTransport http;
    serve_manifest(http, "https://example.com/space.json", kPlaza, "https://evil.example.org/x/space.json");
    auto r = Navigator(http).resolve("example.com/space.json");
    REQUIRE(r.ok());
    CHECK(r.manifest->scene.url.str() == "https://example.com/scene.glb");
}

TEST_CASE("Navigator: HTML page with a link tag", "[navigator]") {
    FakeTransport http;
    serve_html(http, "https://example.com/museum/hall-2",
               R"(<!doctype html><html><head><title>Hall</title>
                  <LINK href='/spaces/hall-2.json' REL="alternate webspace"></head></html>)");
    serve_manifest(http, "https://example.com/spaces/hall-2.json");
    auto r = Navigator(http).resolve("example.com/museum/hall-2");
    REQUIRE(r.ok());
    CHECK(r.manifest->url.str() == "https://example.com/spaces/hall-2.json");
    CHECK(r.manifest->scene.url.str() == "https://example.com/spaces/scene.glb");
}

TEST_CASE("Navigator: falls back to /.well-known/webspace", "[navigator]") {
    FakeTransport http;
    serve_html(http, "https://gallery.example.com/", "<html><body>no link here</body></html>");
    http.add("https://gallery.example.com/.well-known/webspace",
             R"({"format":"webspace-index/1","spaces":[{"path":"/","manifest":"/space.json"},
                 {"path":"/east/","manifest":"/east/space.json"}]})");
    serve_manifest(http, "https://gallery.example.com/space.json");
    auto r = Navigator(http).resolve("gallery.example.com");
    REQUIRE(r.ok());
    CHECK(r.manifest->url.str() == "https://gallery.example.com/space.json");

    // A 404 page also falls back to the index; path matches without the slash.
    serve_manifest(http, "https://gallery.example.com/east/space.json");
    auto east = Navigator(http).resolve("gallery.example.com/east");
    REQUIRE(east.ok());
    CHECK(east.manifest->url.str() == "https://gallery.example.com/east/space.json");
}

TEST_CASE("Navigator: errors", "[navigator]") {
    FakeTransport http;
    Navigator nav(http);
    CHECK(nav.resolve("").error == NavError::BadAddress);
    CHECK(nav.resolve("http://example.com/").error == NavError::NotSecure);
    CHECK(nav.resolve("example.com/nothing").error == NavError::NotFound);

    http.add("https://example.com/broken", "").error_times = 100;  // 503
    auto broken = nav.resolve("example.com/broken");
    CHECK(broken.error == NavError::HttpError);
    CHECK(broken.http_status == 503);

    serve_manifest(http, "https://example.com/new", R"({"format":"webspace/2"})");
    CHECK(nav.resolve("example.com/new").error == NavError::UpdateNeeded);
    serve_manifest(http, "https://example.com/bad", R"({"format":"webspace/1"})");
    CHECK(nav.resolve("example.com/bad").error == NavError::InvalidManifest);
    serve_manifest(http, "https://example.com/huge", std::string(300000, ' '));
    CHECK(nav.resolve("example.com/huge").error == NavError::TooLarge);

    auto& down = http.add("https://down.example.com/", "x");
    down.fail_times = 100;
    auto net = nav.resolve("down.example.com");
    CHECK(net.error == NavError::Network);
    CHECK(net.message == "connection reset");  // the transport's reason survives

    http.add("https://example.com/a", "", 302).headers = {{"Location", "/b"}};
    http.add("https://example.com/b", "", 302).headers = {{"Location", "/a"}};
    CHECK(nav.resolve("example.com/a").error == NavError::TooManyRedirects);

    // A redirect to public http is refused, not followed.
    http.add("https://example.com/downgrade", "", 301).headers = {{"Location", "http://example.com/x"}};
    CHECK(nav.resolve("example.com/downgrade").error == NavError::NotSecure);
}

TEST_CASE("Navigator: the address follows HTTP redirects, not link hops", "[navigator]") {
    FakeTransport http;
    // wsd [[redirect]]: the space lives on another server.
    http.add("http://192.168.1.20:8080/gallery", "", 307).headers = {{"Location", "http://192.168.1.21:8081/gallery"}};
    serve_manifest(http, "http://192.168.1.21:8081/gallery", kPlaza, "/gallery/space.json");
    auto r = Navigator(http).resolve("192.168.1.20:8080/gallery#entrance");
    REQUIRE(r.ok());
    CHECK(r.address == "http://192.168.1.21:8081/gallery#entrance");
    CHECK(r.fragment == "entrance");
    CHECK(r.manifest->url.str() == "http://192.168.1.21:8081/gallery/space.json");

    serve_html(http, "https://example.com/museum", R"(<link rel="webspace" href="https://cdn.example.net/m.json">)");
    serve_manifest(http, "https://cdn.example.net/m.json");
    auto h = Navigator(http).resolve("example.com/museum");
    REQUIRE(h.ok());
    CHECK(h.address == "https://example.com/museum");
}

TEST_CASE("Navigator: kept to one site, it says where else to go", "[navigator]") {
    FakeTransport http;
    serve_manifest(http, "https://example.com/plaza");
    http.add("https://example.com/city", "", 307).headers = {{"Location", "https://city.example.com/city"}};
    serve_html(http, "https://example.com/museum", R"(<link rel="webspace" href="https://cdn.example.net/m.json">)");
    Navigator nav(http, "https://example.com");
    CHECK(nav.resolve("webspace://example.com/plaza").ok());

    auto elsewhere = nav.resolve("webspace://other.example.com/plaza#lobby");
    CHECK(elsewhere.error == NavError::OtherSite);
    CHECK(elsewhere.address == "https://other.example.com/plaza#lobby");

    auto redirected = nav.resolve("example.com/city#arrival");
    CHECK(redirected.error == NavError::OtherSite);
    CHECK(redirected.address == "https://city.example.com/city#arrival");

    auto linked = nav.resolve("example.com/museum");
    CHECK(linked.error == NavError::OtherSite);
    CHECK(linked.address == "https://example.com/museum");
}

TEST_CASE("Navigator: plain JSON manifest without the media type", "[navigator]") {
    FakeTransport http;
    http.add("https://example.com/s.json", kPlaza).headers = {{"Content-Type", "application/json"}};
    CHECK(Navigator(http).resolve("example.com/s.json").ok());
}

TEST_CASE("find_webspace_link", "[navigator]") {
    CHECK(find_webspace_link(R"(<link rel="webspace" href="/s.json">)") == "/s.json");
    CHECK(find_webspace_link(R"(<link href=/s.json rel=webspace />)") == "/s.json");
    CHECK(find_webspace_link(R"(<link rel="stylesheet" href="a.css"><link rel="webspace" href="b">)") == "b");
    CHECK_FALSE(find_webspace_link(R"(<link rel="webspaces" href="x">)"));
    CHECK_FALSE(find_webspace_link(R"(<linker rel="webspace" href="x">)"));
    CHECK_FALSE(find_webspace_link(R"(<link rel="webspace">)"));
    CHECK_FALSE(find_webspace_link("<link rel=\"webspace\" href=\"x\""));  // unterminated
    CHECK_FALSE(find_webspace_link(""));
}

TEST_CASE("find_in_index", "[navigator]") {
    const char* idx = R"({"format":"webspace-index/1","spaces":[{"path":"/a/","manifest":"/a/space.json"}]})";
    CHECK(find_in_index(idx, "/a") == "/a/space.json");
    CHECK(find_in_index(idx, "/a/") == "/a/space.json");
    CHECK_FALSE(find_in_index(idx, "/b"));
    CHECK_FALSE(find_in_index(R"({"format":"other","spaces":[]})", "/a"));
    CHECK_FALSE(find_in_index("not json", "/a"));
}

TEST_CASE("History", "[navigator]") {
    History h(3);
    CHECK_FALSE(h.can_back());
    h.visit("a");
    h.visit("b");
    h.visit("b");  // reload is not a new entry
    h.visit("c");
    CHECK(h.size() == 3);
    CHECK(h.back() == "b");
    CHECK(h.back() == "a");
    CHECK(h.back().empty());
    CHECK(h.forward() == "b");
    h.visit("d");  // drops "c"
    CHECK_FALSE(h.can_forward());
    CHECK(h.current() == "d");
    h.visit("e");  // over the cap: oldest goes
    CHECK(h.size() == 3);
    CHECK(h.back() == "d");
    CHECK(h.back() == "b");
    CHECK_FALSE(h.can_back());
    h.replace("B");
    CHECK(h.current() == "B");
}

TEST_CASE("History: entries keep a return state", "[navigator]") {
    History h;
    h.visit("plaza");
    h.set_state("return-at-portal-1");  // leaving plaza through a portal
    h.visit("gallery");
    CHECK(h.state().empty());
    h.set_state("return-at-portal-2");
    CHECK(h.back() == "plaza");
    CHECK(h.state() == "return-at-portal-1");
    CHECK(h.forward() == "gallery");
    CHECK(h.state() == "return-at-portal-2");
    h.back();
    h.visit("other");  // drops gallery and its state
    CHECK(h.state().empty());
    CHECK(h.back() == "plaza");
    CHECK(h.state() == "return-at-portal-1");
    History empty;
    CHECK(empty.state().empty());
    empty.set_state("ignored");
    CHECK(empty.state().empty());
}
