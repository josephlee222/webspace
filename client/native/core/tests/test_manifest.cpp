#include <catch2/catch_test_macros.hpp>
#include <catch2/matchers/catch_matchers_string.hpp>

#include <string>
#include <string_view>

#include "webspace/core/manifest.hpp"
#include "webspace/proto/contract_generated.h"

using namespace webspace::core;
using Catch::Matchers::ContainsSubstring;

namespace {

const Url kBase = *Url::parse("https://example.com/museum/space.json");
constexpr const char* kHash = "9031e79704484f683fc1fabb8151e6e33bc69d5b75664085ddba9c4825f06a83";

Manifest::Result parse(std::string_view json, Version client = {0, 1, 0}, const Url& base = kBase) {
    return Manifest::parse({reinterpret_cast<const uint8_t*>(json.data()), json.size()}, base, client);
}

ManifestError error_of(std::string_view json) {
    return parse(json).error;
}

}  // namespace

TEST_CASE("Manifest: the plaza sample parses", "[manifest]") {
    auto r = parse(R"({
      "format": "webspace/1",
      "title": "Plaza",
      "description": "A paved square",
      "scene": {"url": "scene.glb", "sha256": "9031E79704484F683FC1FABB8151E6E33BC69D5B75664085DDBA9C4825F06A83",
                "bytes": 1608180},
      "spawn": "lobby",
      "environment": {"gravity": -9.81},
      "futureField": {"ignored": true}
    })");
    REQUIRE(r.ok());
    const Manifest& m = *r.manifest;
    CHECK(m.title == "Plaza");
    CHECK(m.description == "A paved square");
    CHECK(m.scene.url.str() == "https://example.com/museum/scene.glb");
    CHECK(m.scene.sha256 == kHash);  // lower-cased
    CHECK(m.scene.bytes == 1608180);
    CHECK(m.spawn == "lobby");
    CHECK(m.gravity == -9.81);
    CHECK_FALSE(m.scene_desktop);
    CHECK(&m.scene_for(DeviceTier::Desktop) == &m.scene);
    CHECK_FALSE(m.realtime_session);
    CHECK(m.auth_mode == "open");
}

TEST_CASE("Manifest: every field of the spec example", "[manifest]") {
    auto r = parse(R"({
      "format": "webspace/1",
      "title": "Museum",
      "thumbnail": "thumb.webp",
      "scene": {"mobile": {"url": "m.glb", "bytes": 10}, "desktop": {"url": "https://cdn.example.net/d.glb"}},
      "chunks": [{"id": "east", "url": "chunks/east.glb", "bounds": [[0, 0, 0], [10, 5, 10]], "sha256": ")" +
                   std::string(kHash) + R"("}],
      "spawn": "atrium",
      "environment": {"sky": "sky.ktx2", "gravity": -3.7, "accent": "#FF5FA2", "fog": {"density": 0.01}},
      "realtime": {"session": "/api/session"},
      "auth": {"mode": "guest"},
      "assetOrigins": ["https://cdn.example.net/path-is-ignored"],
      "minClient": "0.1.0"
    })");
    REQUIRE(r.ok());
    const Manifest& m = *r.manifest;
    CHECK(m.thumbnail->str() == "https://example.com/museum/thumb.webp");
    CHECK(m.scene.url.str() == "https://example.com/museum/m.glb");
    REQUIRE(m.scene_desktop);
    CHECK(m.scene_for(DeviceTier::Desktop).url.str() == "https://cdn.example.net/d.glb");
    CHECK(m.scene_for(DeviceTier::Mobile).url.str() == "https://example.com/museum/m.glb");
    REQUIRE(m.chunks.size() == 1);
    CHECK(m.chunks[0].id == "east");
    CHECK(m.chunks[0].asset.url.str() == "https://example.com/museum/chunks/east.glb");
    CHECK(m.chunks[0].max[1] == 5);
    CHECK(m.sky->str() == "https://example.com/museum/sky.ktx2");
    CHECK(m.gravity == -3.7);
    CHECK(m.accent == "#ff5fa2");
    REQUIRE(m.realtime_session);
    CHECK(m.realtime_session->str() == "https://example.com/api/session");
    CHECK(m.auth_mode == "guest");
    REQUIRE(m.asset_origins.size() == 1);
    CHECK(m.asset_origins[0] == "https://cdn.example.net");
    CHECK(m.allows_origin(*Url::parse("https://cdn.example.net/x")));
    CHECK_FALSE(m.allows_origin(*Url::parse("https://other.example.net/x")));
}

TEST_CASE("Manifest: the look of a space (sky colours, sun, ambient, fog, edges)", "[manifest]") {
    auto r = parse(R"({
      "format": "webspace/1", "title": "Voxels", "scene": {"url": "s.glb"},
      "environment": {
        "sky_colors": {"top": "#2F6FC0", "horizon": "#a9cfe6"},
        "sun": {"yaw": -35, "elevation": 45, "color": "#fff1d6", "energy": 1.6, "shadows": false},
        "ambient": {"color": "#a9cfe6", "energy": 0.55},
        "fog": {"color": "#b8d6e8", "density": 0.004},
        "edges": "crisp"
      }
    })");
    REQUIRE(r.ok());
    const Look& l = r.manifest->look;
    CHECK(l.sky_colors.top == "#2f6fc0");
    CHECK(l.sky_colors.horizon == "#a9cfe6");
    CHECK(l.sky_colors.ground.empty());
    CHECK(l.sun.yaw == -35.0);
    CHECK(l.sun.elevation == 45.0);
    CHECK(l.sun.color == "#fff1d6");
    CHECK(l.sun.energy == 1.6);
    REQUIRE(l.sun.shadows.has_value());
    CHECK_FALSE(*l.sun.shadows);
    CHECK(l.ambient.color == "#a9cfe6");
    CHECK(l.ambient.energy == 0.55);
    CHECK(l.fog.density == 0.004);
    CHECK(l.edges == "crisp");

    // Nothing set: every part keeps the client's default.
    auto plain = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{}})");
    REQUIRE(plain.ok());
    CHECK_FALSE(plain.manifest->look.sun.yaw.has_value());
    CHECK_FALSE(plain.manifest->look.sun.shadows.has_value());
    CHECK(plain.manifest->look.edges.empty());

    // An edges value from a newer format is ignored, not an error.
    auto future =
        parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"edges":"soft"}})");
    REQUIRE(future.ok());
    CHECK(future.manifest->look.edges.empty());
}

TEST_CASE("Manifest: bad look fields name the field", "[manifest]") {
    auto bad = [](const char* env) {
        return parse(std::string(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":)") + env +
                     "}");
    };
    auto sun = bad(R"({"sun":{"elevation":120}})");
    CHECK(sun.error == ManifestError::InvalidField);
    CHECK_THAT(sun.message, ContainsSubstring("environment.sun.elevation"));
    CHECK(bad(R"({"sun":"noon"})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"sun":{"energy":-1}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"sun":{"shadows":"yes"}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"sky_colors":{"top":"blue"}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"ambient":{"energy":"bright"}})").error == ManifestError::InvalidField);
    auto fog = bad(R"({"fog":{"density":2}})");
    CHECK_THAT(fog.message, ContainsSubstring("environment.fog.density must be a number from 0 to 1"));
    CHECK(bad(R"({"edges":3})").error == ManifestError::InvalidField);
}

TEST_CASE("Manifest: environment.skybox", "[manifest][sky]") {
    auto r = parse(R"({
      "format": "webspace/1", "title": "Sky", "scene": {"url": "s.glb"},
      "environment": {
        "sky": "old.png",
        "skybox": {
          "preset": "pastel",
          "clouds": {"cover": 0.4, "speed": 1.5, "color": "#FFFFFF"},
          "horizon": "hills",
          "time": {"hour": 17.5, "cycle_minutes": 20},
          "image": "sky/sunset.ktx2"
        }
      }
    })");
    REQUIRE(r.ok());
    const Manifest& m = *r.manifest;
    REQUIRE(m.skybox.has_value());
    CHECK(m.skybox->preset == "pastel");
    CHECK(m.skybox->horizon == "hills");
    CHECK(m.skybox->clouds.cover == 0.4);
    CHECK(m.skybox->clouds.speed == 1.5);
    CHECK(m.skybox->clouds.color == "#ffffff");
    CHECK(m.skybox->hour == 17.5);
    CHECK(m.skybox->cycle_minutes == 20.0);
    // skybox.image wins over the v0.1 sky string, which old apps still use.
    REQUIRE(m.sky.has_value());
    CHECK(m.sky->str() == "https://example.com/museum/sky/sunset.ktx2");
    CHECK(m.sky_faces.empty());

    // No skybox: none, and the old sky string is the image.
    auto old = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"sky":"a.png"}})");
    REQUIRE(old.ok());
    CHECK_FALSE(old.manifest->skybox.has_value());
    CHECK(old.manifest->sky->str() == "https://example.com/museum/a.png");

    // Values from a newer format fall back instead of failing the space.
    auto future = parse(
        R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"skybox":{"preset":"aurora","horizon":"mountains"}}})");
    REQUIRE(future.ok());
    REQUIRE(future.manifest->skybox.has_value());
    CHECK(future.manifest->skybox->preset.empty());
    CHECK(future.manifest->skybox->horizon.empty());
}

TEST_CASE("Manifest: weather and the megacity skyline", "[manifest][sky]") {
    auto r = parse(R"({
      "format": "webspace/1", "title": "City", "scene": {"url": "s.glb"},
      "environment": {
        "weather": {"rain": 0.4, "wet": 0.8, "wind": 6, "wind_yaw": 30},
        "skybox": {"preset": "night", "horizon": "city", "skyline": "megacity"}
      }
    })");
    REQUIRE(r.ok());
    const Manifest& m = *r.manifest;
    CHECK(m.look.weather.rain == 0.4);
    CHECK(m.look.weather.wet == 0.8);
    CHECK(m.look.weather.wind == 6.0);
    CHECK(m.look.weather.wind_yaw == 30.0);
    CHECK(m.skybox->horizon == "city");
    CHECK(m.skybox->skyline == "megacity");

    auto dry = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"}})");
    REQUIRE(dry.ok());
    CHECK_FALSE(dry.manifest->look.weather.rain.has_value());

    auto with = [](const std::string& weather) {
        return error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"weather":)" +
                        weather + "}}");
    };
    CHECK(with(R"({"rain":1.5})") == ManifestError::InvalidField);
    CHECK(with(R"({"wet":"yes"})") == ManifestError::InvalidField);
    CHECK(with(R"({"wind":40})") == ManifestError::InvalidField);
    CHECK(with(R"("rain")") == ManifestError::InvalidField);
    // A skyline from a newer app is left out, keeping the horizon.
    auto future = parse(
        R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"skybox":{"horizon":"city","skyline":"arcology"}}})");
    REQUIRE(future.ok());
    CHECK(future.manifest->skybox->skyline.empty());
    CHECK(future.manifest->skybox->horizon == "city");
}

TEST_CASE("Manifest: skybox cubemap faces", "[manifest][sky]") {
    auto r = parse(R"({
      "format": "webspace/1", "title": "Cube", "scene": {"url": "s.glb"},
      "environment": {"skybox": {"image": "pano.png",
        "cubemap": ["px.ktx2", "nx.ktx2", "py.ktx2", "ny.ktx2", "pz.ktx2", "nz.ktx2"]}}
    })");
    REQUIRE(r.ok());
    REQUIRE(r.manifest->sky_faces.size() == 6);
    CHECK(r.manifest->sky_faces[0].str() == "https://example.com/museum/px.ktx2");
    CHECK(r.manifest->sky_faces[5].str() == "https://example.com/museum/nz.ktx2");
    CHECK_FALSE(r.manifest->sky.has_value());  // the faces win

    auto five = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},
      "environment":{"skybox":{"cubemap":["a","b","c","d","e"]}}})");
    CHECK(five.error == ManifestError::InvalidField);
    CHECK_THAT(five.message, ContainsSubstring("environment.skybox.cubemap must list six images"));
    auto elsewhere = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},
      "environment":{"skybox":{"cubemap":["a","b","c","d","e","https://evil.example/f.png"]}}})");
    CHECK(elsewhere.error == ManifestError::OriginNotAllowed);
    CHECK_THAT(elsewhere.message, ContainsSubstring("environment.skybox.cubemap[5]"));
}

TEST_CASE("Manifest: bad skybox fields name the field", "[manifest][sky]") {
    auto bad = [](const char* skybox) {
        return parse(
            std::string(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"skybox":)") +
            skybox + "}}");
    };
    CHECK(bad(R"("day")").error == ManifestError::InvalidField);
    auto hour = bad(R"({"time":{"hour":25}})");
    CHECK(hour.error == ManifestError::InvalidField);
    CHECK_THAT(hour.message, ContainsSubstring("environment.skybox.time.hour must be a number from 0 to 24"));
    CHECK(bad(R"({"time":{"cycle_minutes":-1}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"clouds":{"cover":1.5}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"clouds":{"color":"white"}})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"clouds":true})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"preset":4})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"image":7})").error == ManifestError::InvalidField);
    CHECK(bad(R"({"cubemap":"px.png"})").error == ManifestError::InvalidField);
}

TEST_CASE("Manifest: size cap is checked before parsing", "[manifest]") {
    std::string big(webspace::contract::kMaxManifestBytes + 1, ' ');
    CHECK(error_of(big) == ManifestError::TooLarge);
    // Exactly at the cap is fine (padding after a valid document).
    std::string ok = R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"}})";
    ok.resize(webspace::contract::kMaxManifestBytes, ' ');
    CHECK(parse(ok).ok());
}

TEST_CASE("Manifest: format and version", "[manifest]") {
    CHECK(error_of("{not json") == ManifestError::InvalidJson);
    CHECK(error_of("") == ManifestError::InvalidJson);
    CHECK(error_of("[1,2]") == ManifestError::NotAManifest);
    CHECK(error_of(R"({"title":"x"})") == ManifestError::NotAManifest);
    CHECK(error_of(R"({"format":"gltf"})") == ManifestError::NotAManifest);
    CHECK(error_of(R"({"format":"webspace/2"})") == ManifestError::UpdateNeeded);

    const char* needs_020 = R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"minClient":"0.2.0"})";
    auto old = parse(needs_020, {0, 1, 9});
    CHECK(old.error == ManifestError::UpdateNeeded);
    CHECK_THAT(old.message, ContainsSubstring("0.2.0"));
    CHECK(parse(needs_020, {0, 2, 0}).ok());
    CHECK(parse(needs_020, {1, 0, 0}).ok());
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"minClient":"soon"})") ==
          ManifestError::InvalidField);
}

TEST_CASE("Manifest: required and typed fields", "[manifest]") {
    CHECK(error_of(R"({"format":"webspace/1","scene":{"url":"s.glb"}})") == ManifestError::MissingField);
    CHECK(error_of(R"({"format":"webspace/1","title":"","scene":{"url":"s.glb"}})") == ManifestError::MissingField);
    CHECK(error_of(R"({"format":"webspace/1","title":5,"scene":{"url":"s.glb"}})") == ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T"})") == ManifestError::MissingField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":"s.glb"})") == ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{}})") == ManifestError::MissingField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"desktop":{"url":"d.glb"}}})") ==
          ManifestError::MissingField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb","sha256":"abc"}})") ==
          ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb","bytes":-1}})") ==
          ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb","bytes":1.5}})") ==
          ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"gravity":"down"}})") ==
          ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"accent":"pink"}})") ==
          ManifestError::InvalidField);
    CHECK(
        error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"environment":{"accent":"#ff5fa"}})") ==
        ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"auth":"open"})") ==
          ManifestError::InvalidField);

    auto r = parse(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb","sha256":"zz"}})");
    CHECK_THAT(r.message, ContainsSubstring("scene.sha256"));
}

TEST_CASE("Manifest: chunks", "[manifest]") {
    auto with = [](const std::string& chunk) {
        return error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[)" + chunk + "]}");
    };
    CHECK(with(R"({"id":"a","url":"a.glb","bounds":[[0,0,0],[1,1,1]]})") == ManifestError::None);
    CHECK(with(R"({"url":"a.glb","bounds":[[0,0,0],[1,1,1]]})") == ManifestError::MissingField);
    CHECK(with(R"({"id":"a","url":"a.glb"})") == ManifestError::InvalidField);
    CHECK(with(R"({"id":"a","url":"a.glb","bounds":[[0,0],[1,1,1]]})") == ManifestError::InvalidField);
    CHECK(with(R"({"id":"a","url":"a.glb","bounds":[[2,0,0],[1,1,1]]})") == ManifestError::InvalidField);
    CHECK(with(R"({"id":"a","url":"a.glb","bounds":[[0,"x",0],[1,1,1]]})") == ManifestError::InvalidField);

    std::string many;
    for (size_t i = 0; i <= webspace::contract::kMaxChunks; ++i) {
        if (i) many += ',';
        many += R"({"id":"c)" + std::to_string(i) + R"(","url":"c.glb","bounds":[[0,0,0],[1,1,1]]})";
    }
    CHECK(with(many) == ManifestError::InvalidField);
    // Ids are unique (the streamer keys chunks by id).
    CHECK(
        with(
            R"({"id":"a","url":"a.glb","bounds":[[0,0,0],[1,1,1]]},{"id":"a","url":"b.glb","bounds":[[0,0,0],[1,1,1]]})") ==
        ManifestError::InvalidField);
}

TEST_CASE("Manifest: chunk radii and covers", "[manifest]") {
    const std::string head = R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"chunks":[)";
    auto with = [&](const std::string& chunks) { return error_of(head + chunks + "]}"); };
    auto chunk = [](const std::string& id, const std::string& extra) {
        return R"({"id":")" + id + R"(","url":")" + id + R"(.glb","bounds":[[0,0,0],[1,1,1]])" + extra + "}";
    };

    SECTION("defaults") {
        auto r = parse(head + chunk("a", "") + "]}");
        REQUIRE(r.error == ManifestError::None);
        CHECK(r.manifest->chunks[0].load == webspace::contract::kDefaultChunkLoad);
        CHECK(r.manifest->chunks[0].free ==
              webspace::contract::kDefaultChunkLoad * webspace::contract::kChunkFreeFactor);
        CHECK(r.manifest->chunks[0].covers.empty());
    }
    SECTION("rings and covers") {
        auto r = parse(head + chunk("mid", R"(,"load":350,"free":420)") + "," +
                       chunk("near", R"(,"load":60,"covers":["mid"])") + "]}");
        REQUIRE(r.error == ManifestError::None);
        CHECK(r.manifest->chunks[0].load == 350.0);
        CHECK(r.manifest->chunks[0].free == 420.0);
        CHECK(r.manifest->chunks[1].free == 90.0);
        REQUIRE(r.manifest->chunks[1].covers.size() == 1);
        CHECK(r.manifest->chunks[1].covers[0] == "mid");
    }
    SECTION("a long chain is fine") {
        std::string list;
        for (int i = 0; i < 200; ++i) {
            if (i) list += ',';
            list += chunk("c" + std::to_string(i), i ? R"(,"covers":["c)" + std::to_string(i - 1) + R"("])" : "");
        }
        CHECK(with(list) == ManifestError::None);
    }
    SECTION("refused") {
        CHECK(with(chunk("a", R"(,"load":0)")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"load":"far")")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"load":20000)")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"load":100,"free":50)")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":"b")")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":[""])")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":["a"])")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":["b"])")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":["b","b"])") + "," + chunk("b", "")) == ManifestError::InvalidField);
        CHECK(with(chunk("a", R"(,"covers":["b"])") + "," + chunk("b", R"(,"covers":["c"])") + "," +
                   chunk("c", R"(,"covers":["a"])")) == ManifestError::InvalidField);
        auto r = parse(head + chunk("a", R"(,"covers":["ghost"])") + "]}");
        CHECK_THAT(r.message, ContainsSubstring("ghost"));
    }
}

TEST_CASE("Manifest: asset origins", "[manifest]") {
    // Another origin without assetOrigins is refused, wherever the URL sits.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"https://cdn.example.net/s.glb"}})") ==
          ManifestError::OriginNotAllowed);
    CHECK(
        error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"thumbnail":"https://x.net/t.png"})") ==
        ManifestError::OriginNotAllowed);
    // Same host, different port or scheme is a different origin.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"https://example.com:8443/s.glb"}})") ==
          ManifestError::OriginNotAllowed);
    // Protocol-relative URLs inherit https and stay on the origin.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"//example.com/s.glb"}})") ==
          ManifestError::None);
    // Listed origin is fine.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","assetOrigins":["https://cdn.example.net"],
                     "scene":{"url":"https://cdn.example.net/s.glb"}})") == ManifestError::None);
    // Public http asset origin is refused by the URL rules.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","assetOrigins":["http://cdn.example.net"],
                     "scene":{"url":"s.glb"}})") == ManifestError::InvalidField);
    CHECK(error_of(R"({"format":"webspace/1","title":"T","assetOrigins":"https://cdn.example.net",
                     "scene":{"url":"s.glb"}})") == ManifestError::InvalidField);
    // Bad URLs are invalid, not silently dropped.
    CHECK(error_of(R"({"format":"webspace/1","title":"T","scene":{"url":"ftp://example.com/s.glb"}})") ==
          ManifestError::InvalidField);
}

TEST_CASE("Manifest: realtime session rules", "[manifest]") {
    auto rt = [](const std::string& url, const Url& base = kBase) {
        return parse(
            R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"realtime":{"session":")" + url + R"("}})",
            {0, 1, 0}, base);
    };
    CHECK(rt("/api/session").manifest->realtime_session->str() == "https://example.com/api/session");
    CHECK(rt("session").manifest->realtime_session->str() == "https://example.com/museum/session");
    CHECK_FALSE(rt("").manifest->realtime_session);
    CHECK(rt("https://other.example.com/api/session").error == ManifestError::InvalidField);  // another origin
    CHECK(rt("wss://example.com/rt").error == ManifestError::InvalidField);
    const Url lan = *Url::parse("http://192.168.1.20:8080/plaza/space.json");
    CHECK(rt("/api/session", lan).manifest->realtime_session->str() == "http://192.168.1.20:8080/api/session");
}

TEST_CASE("Manifest: LAN manifest resolves assets over http", "[manifest]") {
    const Url lan = *Url::parse("http://192.168.1.20:8080/plaza/space.json");
    auto r = parse(R"({"format":"webspace/1","title":"Plaza","scene":{"url":"scene.glb"}})", {0, 1, 0}, lan);
    REQUIRE(r.ok());
    CHECK(r.manifest->scene.url.str() == "http://192.168.1.20:8080/plaza/scene.glb");
    CHECK_FALSE(r.manifest->scene.url.is_secure());
}

TEST_CASE("parse_version", "[manifest]") {
    Version v{};
    CHECK(parse_version("1.2.3", v));
    CHECK((v.major == 1 && v.minor == 2 && v.patch == 3));
    CHECK(parse_version("2", v));
    CHECK((v.major == 2 && v.minor == 0 && v.patch == 0));
    CHECK(parse_version("0.10", v));
    CHECK(v.minor == 10);
    for (const char* bad : {"", "1.", ".1", "1.2.3.4", "1.x", "v1", "-1.0", "1..2", "1.2.3 "}) {
        CAPTURE(bad);
        CHECK_FALSE(parse_version(bad, v));
    }
    CHECK(compare({0, 1, 0}, {0, 1, 0}) == 0);
    CHECK(compare({0, 1, 0}, {0, 2, 0}) < 0);
    CHECK(compare({1, 0, 0}, {0, 9, 9}) > 0);
}

TEST_CASE("Manifest: logic file on the manifest's origin only", "[manifest][logic]") {
    const auto logic_of = [](std::string_view extra) {
        const std::string json =
            R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"assetOrigins":["https://cdn.example.net"])" +
            std::string(extra) + "}";
        auto r = parse(json);
        REQUIRE(r.ok());
        return r.manifest->logic ? r.manifest->logic->str() : std::string();
    };
    CHECK(logic_of(R"(,"logic":"logic.json")") == "https://example.com/museum/logic.json");
    CHECK(logic_of("").empty());
    // Not a string, or another origin (even a listed asset origin): the space
    // loads without logic.
    CHECK(logic_of(R"(,"logic":{"url":"logic.json"})").empty());
    CHECK(logic_of(R"(,"logic":"https://cdn.example.net/logic.json")").empty());
    CHECK(logic_of(R"(,"logic":"http://[bad")").empty());
}

TEST_CASE("Manifest: the credits of a remix", "[manifest][credits]") {
    const auto credits_of = [](std::string_view credits) {
        const std::string json = R"({"format":"webspace/1","title":"T","scene":{"url":"s.glb"},"credits":)" +
                                 std::string(credits) + "}";
        auto r = parse(json);
        REQUIRE(r.ok());
        return r.manifest->credits;
    };
    const auto two = credits_of(R"([{"title":"Sunset Arena","by":"Ada","address":"make.example.org/arena"},
                                    {"title":"Team Arena"}])");
    REQUIRE(two.size() == 2);
    CHECK(two[0].title == "Sunset Arena");
    CHECK(two[0].by == "Ada");
    CHECK(two[0].address == "make.example.org/arena");
    CHECK(two[1].by.empty());
    CHECK(two[1].address.empty());

    // What can't be read is left out; the space still opens.
    CHECK(credits_of(R"("Ada")").empty());
    CHECK(credits_of(R"([1, {"by":"Ada"}, {"title":""}, {"title":3}])").empty());
    for (const char* bad : {"https://example.org/x", "javascript:alert(1)", "example.org/a b", "//example.org"}) {
        CAPTURE(bad);
        const auto one = credits_of(R"([{"title":"T","address":")" + std::string(bad) + R"("}])");
        REQUIRE(one.size() == 1);
        CHECK(one[0].address.empty());
    }
    std::string many = "[";
    for (int i = 0; i < 40; ++i) many += std::string(i ? "," : "") + R"({"title":"T"})";
    CHECK(credits_of(many + "]").size() == webspace::contract::kMaxCredits);
}
