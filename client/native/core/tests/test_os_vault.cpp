#include <catch2/catch_test_macros.hpp>

#include <string_view>
#include <vector>

#include "webspace/core/os_vault.hpp"

using namespace webspace::core;

namespace {
std::vector<uint8_t> bytes(std::string_view s) {
    return {s.begin(), s.end()};
}
}  // namespace

TEST_CASE("os vault round trip where the OS has one", "[os_vault]") {
    const auto secret = bytes("[identity]\nroot=\"abc\"\n");
    const auto sealed = os_vault_protect(secret);
    if (os_vault_kind() == OsVaultKind::None) {
        CHECK(sealed.empty());
        CHECK(os_vault_unprotect(secret).empty());
        return;
    }
    REQUIRE_FALSE(sealed.empty());
    CHECK(sealed != secret);
    CHECK(os_vault_unprotect(sealed) == secret);

    auto changed = sealed;
    changed[changed.size() / 2] ^= 0x40;
    CHECK(os_vault_unprotect(changed).empty());
    CHECK(os_vault_unprotect({}).empty());
}
