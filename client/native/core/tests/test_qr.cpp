#include <catch2/catch_test_macros.hpp>

#include <string>

#include "webspace/core/qr.hpp"

using namespace webspace::core;

namespace {

// The square in a corner that a camera looks for: dark, light, dark.
bool has_finder(const QrCode& q, int left, int top) {
    for (int y = 0; y < 7; ++y) {
        for (int x = 0; x < 7; ++x) {
            const bool edge = x == 0 || x == 6 || y == 0 || y == 6;
            const bool middle = x >= 2 && x <= 4 && y >= 2 && y <= 4;
            const auto at = static_cast<size_t>((top + y) * q.size + left + x);
            if ((q.modules[at] == 1) != (edge || middle)) return false;
        }
    }
    return true;
}

}  // namespace

TEST_CASE("a link becomes a small QR code", "[qr]") {
    const QrCode q = qr_encode("https://example.org/_link/abc");
    REQUIRE(q.size == 29);
    REQUIRE(q.modules.size() == 29 * 29);
    CHECK(has_finder(q, 0, 0));
    CHECK(has_finder(q, 22, 0));
    CHECK(has_finder(q, 0, 22));
    CHECK_FALSE(has_finder(q, 22, 22));
}

TEST_CASE("text a phone couldn't read off a screen gives no QR code", "[qr]") {
    CHECK(qr_encode("").size == 0);
    CHECK(qr_encode(std::string(300, 'a')).size == 69);
    CHECK(qr_encode(std::string(500, 'a')).size == 0);
    CHECK(qr_encode(std::string(5000, 'a')).size == 0);
}
