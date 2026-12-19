#include "webspace/core/os_vault.hpp"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
// wincrypt.h needs windows.h first (CryptProtectData, DATA_BLOB).
#include <wincrypt.h>
#endif

#include <limits>

namespace webspace::core {

#ifdef _WIN32

namespace {

// Extra entropy: another app running as the same user must also know this
// to open the blob (it stops casual reuse, not a determined local attacker).
constexpr char kEntropy[] = "webspace/identity/vault/1";

DATA_BLOB entropy_blob() {
    DATA_BLOB b;
    b.pbData = reinterpret_cast<BYTE*>(const_cast<char*>(kEntropy));
    b.cbData = static_cast<DWORD>(sizeof(kEntropy) - 1);
    return b;
}

std::vector<uint8_t> take(DATA_BLOB& out) {
    std::vector<uint8_t> v(out.pbData, out.pbData + out.cbData);
    SecureZeroMemory(out.pbData, out.cbData);
    LocalFree(out.pbData);
    return v;
}

}  // namespace

OsVaultKind os_vault_kind() {
    return OsVaultKind::Dpapi;
}

std::vector<uint8_t> os_vault_protect(std::span<const uint8_t> secret) {
    if (secret.size() > std::numeric_limits<DWORD>::max()) return {};
    DATA_BLOB in{static_cast<DWORD>(secret.size()), const_cast<BYTE*>(secret.data())};
    DATA_BLOB entropy = entropy_blob();
    DATA_BLOB out{};
    if (!CryptProtectData(&in, L"Webspace identity", &entropy, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) {
        return {};
    }
    return take(out);
}

std::vector<uint8_t> os_vault_unprotect(std::span<const uint8_t> blob) {
    if (blob.empty() || blob.size() > std::numeric_limits<DWORD>::max()) return {};
    DATA_BLOB in{static_cast<DWORD>(blob.size()), const_cast<BYTE*>(blob.data())};
    DATA_BLOB entropy = entropy_blob();
    DATA_BLOB out{};
    if (!CryptUnprotectData(&in, nullptr, &entropy, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) {
        return {};
    }
    return take(out);
}

#else

OsVaultKind os_vault_kind() {
    return OsVaultKind::None;
}

std::vector<uint8_t> os_vault_protect(std::span<const uint8_t>) {
    return {};
}

std::vector<uint8_t> os_vault_unprotect(std::span<const uint8_t>) {
    return {};
}

#endif

}  // namespace webspace::core
