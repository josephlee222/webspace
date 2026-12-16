#include <catch2/catch_test_macros.hpp>

#include <string>
#include <vector>

#include "webspace/core/url.hpp"

using webspace::core::Url;
using webspace::core::UrlError;

namespace {

struct InputCase {
    const char* typed;
    const char* want;  // normalised URL, or nullptr when it must be refused
    UrlError error = UrlError::None;
};

// The spec's address table plus the normalisation rules.
const std::vector<InputCase> kInputs = {
    // Spec address table.
    {"gallery.example.com", "https://gallery.example.com/"},
    {"example.com/museum/hall-2", "https://example.com/museum/hall-2"},
    {"webspace://example.com/museum#atrium", "https://example.com/museum#atrium"},
    {"http://192.168.1.20:8080/test", "http://192.168.1.20:8080/test"},
    // Schemes.
    {"https://example.com", "https://example.com/"},
    {"HTTPS://Example.COM/Path", "https://example.com/Path"},
    {"WebSpace://example.com/a", "https://example.com/a"},
    {"ftp://example.com/", nullptr, UrlError::BadScheme},
    {"javascript:alert(1)", nullptr, UrlError::BadPort},
    {"mailto:a@b.c", nullptr, UrlError::UserInfo},
    {"file:///etc/passwd", nullptr, UrlError::BadScheme},
    // LAN and localhost default to http; public hosts to https.
    {"localhost:8080/plaza", "http://localhost:8080/plaza"},
    {"192.168.1.20:8080/plaza", "http://192.168.1.20:8080/plaza"},
    {"10.0.0.5/plaza", "http://10.0.0.5/plaza"},
    {"172.16.4.1/x", "http://172.16.4.1/x"},
    {"172.32.0.1/x", "https://172.32.0.1/x"},
    {"127.0.0.1:9000", "http://127.0.0.1:9000/"},
    {"printer.local/space", "http://printer.local/space"},
    {"[::1]:8080/a", "http://[::1]:8080/a"},
    {"8.8.8.8/x", "https://8.8.8.8/x"},
    // http to a public host is refused.
    {"http://example.com/", nullptr, UrlError::NotSecure},
    {"http://8.8.8.8/", nullptr, UrlError::NotSecure},
    // Ports.
    {"https://example.com:443/a", "https://example.com/a"},
    {"http://localhost:80/a", "http://localhost/a"},
    {"https://example.com:8443/a", "https://example.com:8443/a"},
    {"https://example.com:/a", "https://example.com/a"},
    {"https://example.com:0/a", nullptr, UrlError::BadPort},
    {"https://example.com:65536/a", nullptr, UrlError::BadPort},
    {"https://example.com:8x/a", nullptr, UrlError::BadPort},
    // Paths: dot segments, escapes, empty path.
    {"https://example.com/a/./b/../c", "https://example.com/a/c"},
    {"https://example.com/../../a", "https://example.com/a"},
    {"https://example.com/a%2fb", "https://example.com/a%2Fb"},
    {"https://example.com/hall 2", "https://example.com/hall%202"},
    {"https://example.com/caf\xc3\xa9", "https://example.com/caf%C3%A9"},
    {"https://example.com?x=1", "https://example.com/?x=1"},
    {"https://example.com/a?b=c d#e f", "https://example.com/a?b=c%20d#e%20f"},
    {"https://example.com/a#", "https://example.com/a#"},
    // Hosts.
    {"https://user:pw@example.com/", nullptr, UrlError::UserInfo},
    {"https://@example.com/", nullptr, UrlError::UserInfo},
    {"https:///path", nullptr, UrlError::BadHost},
    {"https://exa mple.com/", nullptr, UrlError::BadHost},
    {"https://b\xc3\xbc"
     "cher.de/",
     nullptr, UrlError::BadHost},
    {"https://example..com/", nullptr, UrlError::BadHost},
    {"https://example.com./a", "https://example.com/a"},
    {"https://[::1/", nullptr, UrlError::BadHost},
    {"https://[2001:db8::1]:8443/", "https://[2001:db8::1]:8443/"},
    // Whitespace and empty input.
    {"   example.com/a  ", "https://example.com/a"},
    {"", nullptr, UrlError::Empty},
    {"   ", nullptr, UrlError::Empty},
};

}  // namespace

TEST_CASE("address bar input is normalised as in the spec's table", "[url]") {
    REQUIRE(kInputs.size() >= 40);
    for (const auto& c : kInputs) {
        INFO("typed: " << c.typed);
        UrlError err = UrlError::None;
        auto u = Url::from_input(c.typed, &err);
        if (c.want) {
            REQUIRE(u.has_value());
            CHECK(u->str() == c.want);
            CHECK(err == UrlError::None);
        } else {
            CHECK_FALSE(u.has_value());
            CHECK(err == c.error);
        }
    }
}

TEST_CASE("fragment, origin and security", "[url]") {
    auto u = Url::from_input("webspace://Example.com:8443/museum?a=1#atrium");
    REQUIRE(u);
    CHECK(u->fragment() == "atrium");
    CHECK(u->has_fragment());
    CHECK(u->origin() == "https://example.com:8443");
    CHECK(u->without_fragment() == "https://example.com:8443/museum?a=1");
    CHECK(u->is_secure());
    CHECK(u->port() == 8443);

    auto lan = Url::from_input("192.168.1.20:8080/plaza");
    REQUIRE(lan);
    CHECK_FALSE(lan->is_secure());
    CHECK(lan->origin() == "http://192.168.1.20:8080");
    CHECK(Url::from_input("https://example.com/a")->origin() == "https://example.com");
}

TEST_CASE("relative references resolve like RFC 3986 section 5.4", "[url]") {
    // RFC 3986 normal and abnormal examples, on an https base.
    auto base = Url::parse("https://a.example/b/c/d;p?q");
    REQUIRE(base);
    struct R {
        const char* ref;
        const char* want;
    };
    const R cases[] = {
        {"g", "https://a.example/b/c/g"},
        {"./g", "https://a.example/b/c/g"},
        {"g/", "https://a.example/b/c/g/"},
        {"/g", "https://a.example/g"},
        {"//g.example/x", "https://g.example/x"},
        {"?y", "https://a.example/b/c/d;p?y"},
        {"g?y", "https://a.example/b/c/g?y"},
        {"#s", "https://a.example/b/c/d;p?q#s"},
        {"g#s", "https://a.example/b/c/g#s"},
        {";x", "https://a.example/b/c/;x"},
        {"", "https://a.example/b/c/d;p?q"},
        {".", "https://a.example/b/c/"},
        {"..", "https://a.example/b/"},
        {"../g", "https://a.example/b/g"},
        {"../..", "https://a.example/"},
        {"../../../g", "https://a.example/g"},
        {"/./g", "https://a.example/g"},
        {"g.", "https://a.example/b/c/g."},
        {"..g", "https://a.example/b/c/..g"},
        {"g;x=1/../y", "https://a.example/b/c/y"},
        {"webspace://other.example/s#x", "https://other.example/s#x"},
        {"scene.glb", "https://a.example/b/c/scene.glb"},
    };
    for (const auto& c : cases) {
        INFO("ref: " << c.ref);
        auto r = base->resolve(c.ref);
        REQUIRE(r);
        CHECK(r->str() == c.want);
    }
    // A manifest on a public host cannot point at http.
    UrlError err{};
    CHECK_FALSE(base->resolve("http://evil.example/x", &err));
    CHECK(err == UrlError::NotSecure);
    CHECK_FALSE(base->resolve("data:text/plain,hi", &err));
    CHECK(err == UrlError::BadScheme);
}

TEST_CASE("is_local_host", "[url]") {
    for (const char* h : {"localhost", "LOCALHOST", "a.localhost", "pi.local", "127.0.0.1", "10.1.2.3",
                          "172.31.255.255", "192.168.0.1", "169.254.1.1", "::1", "fd00::1", "fe80::1"}) {
        INFO(h);
        CHECK(Url::is_local_host(h));
    }
    for (const char* h : {"example.com", "8.8.8.8", "172.15.0.1", "192.169.0.1", "2001:db8::1", "localhost.example.com",
                          "256.1.1.1", "1.2.3"}) {
        INFO(h);
        CHECK_FALSE(Url::is_local_host(h));
    }
}

TEST_CASE("remove_dot_segments", "[url]") {
    using webspace::core::remove_dot_segments;
    CHECK(remove_dot_segments("/a/b/c/./../../g") == "/a/g");
    CHECK(remove_dot_segments("mid/content=5/../6") == "mid/6");
    CHECK(remove_dot_segments("/..") == "/");
    CHECK(remove_dot_segments("") == "");
}
