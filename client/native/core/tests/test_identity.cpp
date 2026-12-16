#include <catch2/catch_test_macros.hpp>

#include <string>

#include "webspace/core/identity.hpp"

using namespace webspace::core;

namespace {
template <size_t N>
std::array<uint8_t, N> hex(const char* s) {
    std::array<uint8_t, N> out{};
    for (size_t i = 0; i < N; ++i) out[i] = static_cast<uint8_t>(std::stoi(std::string(s + 2 * i, 2), nullptr, 16));
    return out;
}
}  // namespace

TEST_CASE("Ed25519 matches RFC 8032 test 1", "[identity]") {
    const auto seed = hex<32>("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60");
    const Identity id(seed);
    REQUIRE(id.public_key() == hex<32>("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"));
    const auto sig = id.sign(std::string_view{});
    REQUIRE(sig == hex<64>("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
                           "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"));
    REQUIRE(Identity::verify(id.public_key(), {}, sig));
    auto bad = sig;
    bad[0] ^= 1;
    REQUIRE_FALSE(Identity::verify(id.public_key(), {}, bad));
    // The text form is what wsd and the config files use.
    REQUIRE(id.public_key_text() == "11qYAYKxCrfVS_7TyWQHOg7hcvPapiMlrwIaaPcHURo");
}

TEST_CASE("base64url round-trips and rejects bad input", "[identity]") {
    const std::string cases[] = {"", "f", "fo", "foo", "foob", "fooba", "foobar", std::string("\xff\xfe\x00", 3)};
    for (const std::string& s : cases) {
        const auto enc = base64url_encode({reinterpret_cast<const uint8_t*>(s.data()), s.size()});
        REQUIRE(enc.find('=') == std::string::npos);
        REQUIRE(base64url_decode(enc) == s);
    }
    REQUIRE(base64url_encode(std::array<uint8_t, 3>{0xfb, 0xff, 0xbf}) == "-_-_");
    REQUIRE_FALSE(base64url_decode("a").has_value());
    REQUIRE_FALSE(base64url_decode("ab+c").has_value());
    REQUIRE_FALSE(base64url_decode("Zh").has_value());  // non-zero leftover bits
}
