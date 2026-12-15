#include <catch2/catch_test_macros.hpp>

#include <string>

#include "webspace/core/version.hpp"

TEST_CASE("version string matches version numbers", "[version]") {
    const auto v = webspace::core::version_numbers();
    const std::string expected =
        std::to_string(v.major) + "." + std::to_string(v.minor) + "." + std::to_string(v.patch);
    REQUIRE(webspace::core::version() == expected);
}

TEST_CASE("version is at least 0.1.0", "[version]") {
    const auto v = webspace::core::version_numbers();
    REQUIRE(v.major >= 0);
    REQUIRE((v.major > 0 || v.minor >= 1));
}
