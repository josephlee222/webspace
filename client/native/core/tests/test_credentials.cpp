#include <catch2/catch_test_macros.hpp>

#include "webspace/core/credentials.hpp"
#include "webspace/core/url.hpp"

namespace creds = webspace::core::credentials;
using webspace::core::Url;

namespace {
std::string for_text(const char* text) {
    return creds::for_url(*Url::parse(text));
}
}  // namespace

TEST_CASE("credentials go only to their origin and path", "[credentials]") {
    creds::clear_all();
    CHECK(for_text("https://a.example/x~draft/space.json").empty());
    creds::set("https://a.example", "/x~draft/", "Bearer t1");
    CHECK(for_text("https://a.example/x~draft") == "Bearer t1");
    CHECK(for_text("https://a.example/x~draft/space.json") == "Bearer t1");
    CHECK(for_text("https://a.example/x~draft/panes/a.json?v=2") == "Bearer t1");
    CHECK(for_text("https://a.example/x~drafts/space.json").empty());
    CHECK(for_text("https://a.example/x/space.json").empty());
    CHECK(for_text("https://b.example/x~draft/space.json").empty());
    CHECK(for_text("http://192.168.1.5:8080/x~draft/space.json").empty());
    CHECK(for_text("https://a.example:8443/x~draft/space.json").empty());

    // The longest path wins; a second set replaces the first.
    creds::set("https://a.example", "/x~draft/inner", "Bearer t2");
    CHECK(for_text("https://a.example/x~draft/inner/a") == "Bearer t2");
    CHECK(for_text("https://a.example/x~draft/other") == "Bearer t1");
    creds::set("https://a.example", "/x~draft", "Bearer t3");
    CHECK(for_text("https://a.example/x~draft/other") == "Bearer t3");

    creds::clear("https://a.example", "/x~draft/inner");
    CHECK(for_text("https://a.example/x~draft/inner/a") == "Bearer t3");
    creds::clear("https://a.example", "");
    CHECK(for_text("https://a.example/x~draft/inner/a").empty());
    creds::set("http://127.0.0.1:8080", "/", "Bearer t4");
    CHECK(for_text("http://127.0.0.1:8080/anything") == "Bearer t4");
    creds::clear_all();
    CHECK(for_text("http://127.0.0.1:8080/anything").empty());
}
