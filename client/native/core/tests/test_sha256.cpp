#include <catch2/catch_test_macros.hpp>

#include <string>
#include <vector>

#include "webspace/core/sha256.hpp"

using webspace::core::Sha256;

static std::string h(std::string_view s) {
    Sha256 x;
    x.update(s);
    return Sha256::hex(x.finish());
}

TEST_CASE("SHA-256 FIPS 180-4 test vectors", "[sha256]") {
    CHECK(h("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
    CHECK(h("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    CHECK(h("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") ==
          "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
    std::string million(1000000, 'a');
    CHECK(h(million) == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0");
}

TEST_CASE("SHA-256 streaming matches one-shot for every split", "[sha256]") {
    std::vector<uint8_t> data(300);
    for (size_t i = 0; i < data.size(); ++i) data[i] = uint8_t(i * 7 + 3);
    const auto want = Sha256::of(data);
    for (size_t split : {0u, 1u, 55u, 56u, 63u, 64u, 65u, 128u, 299u, 300u}) {
        Sha256 s;
        s.update(std::span(data).first(split));
        s.update(std::span(data).subspan(split));
        CHECK(s.finish() == want);
    }
}

TEST_CASE("is_hex_digest", "[sha256]") {
    CHECK(Sha256::is_hex_digest(std::string(64, 'a')));
    CHECK(Sha256::is_hex_digest(std::string(64, 'F')));
    CHECK_FALSE(Sha256::is_hex_digest(std::string(63, 'a')));
    CHECK_FALSE(Sha256::is_hex_digest(std::string(64, 'g')));
}
