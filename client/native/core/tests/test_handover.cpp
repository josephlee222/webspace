#include <catch2/catch_test_macros.hpp>

#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "webspace/core/handover.hpp"

using namespace webspace::core;

namespace {

constexpr std::string_view kOrigin = "https://example.org";
constexpr std::string_view kText = "hello browser";

HandoverKey counting(uint8_t from) {
    HandoverKey k;
    for (uint8_t& b : k) b = from++;
    return k;
}

// The sender's one-time secret (32..63), then the nonce (64..87).
std::vector<uint8_t> random_bytes() {
    std::vector<uint8_t> out(kHandoverRandomBytes);
    for (size_t i = 0; i < out.size(); ++i) out[i] = static_cast<uint8_t>(32 + i);
    return out;
}

std::vector<uint8_t> bytes(std::string_view s) {
    return {s.begin(), s.end()};
}

std::string hex(std::span<const uint8_t> v) {
    static const char* digits = "0123456789abcdef";
    std::string out;
    for (const uint8_t b : v) {
        out += digits[b >> 4];
        out += digits[b & 15];
    }
    return out;
}

}  // namespace

TEST_CASE("a handover matches one made with libsodium", "[handover]") {
    const HandoverKey receiver = handover_public_key(counting(0));
    CHECK(hex(receiver) == "8f40c5adb68f25624ae5b214ea767a6ec94d829d3d7b5e1ad1ba6f3e2138285f");
    CHECK(hex(seal_handover(bytes(kText), receiver, kOrigin, random_bytes())) ==
          "57534b4801000000358072d6365880d1aeea329adf9121383851ed21a28e3b75e965d0d2cd166254404142434445464748494a4b4c4d"
          "4e4f5051525354555657"
          "54cf42445573de4130267e559fcf91e786d8ace99d65527b33e2444c35");
}

TEST_CASE("a handover opens for its receiver and server only", "[handover]") {
    const HandoverKey secret = counting(7);
    const auto message = seal_handover(bytes(kText), handover_public_key(secret), kOrigin, random_bytes());
    REQUIRE(open_handover(message, secret, kOrigin) == bytes(kText));
    CHECK_FALSE(open_handover(message, counting(8), kOrigin));
    CHECK_FALSE(open_handover(message, secret, "https://example.com"));
    for (size_t i = 0; i < message.size(); ++i) {
        auto changed = message;
        changed[i] ^= 1;
        CHECK_FALSE(open_handover(changed, secret, kOrigin));
        CHECK_FALSE(open_handover(std::span(message).first(i), secret, kOrigin));
    }
}

TEST_CASE("a handover refuses what it can't seal", "[handover]") {
    const HandoverKey receiver = handover_public_key(counting(0));
    CHECK(seal_handover(bytes(kText), HandoverKey{}, kOrigin, random_bytes()).empty());
    const auto random = random_bytes();
    CHECK(seal_handover(bytes(kText), receiver, kOrigin, std::span(random).first(55)).empty());
    const std::vector<uint8_t> big(kHandoverMaxPayload + 1);
    CHECK(seal_handover(big, receiver, kOrigin, random_bytes()).empty());
}
