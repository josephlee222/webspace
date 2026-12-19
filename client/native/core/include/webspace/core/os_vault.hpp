#pragma once

#include <cstdint>
#include <span>
#include <vector>

// Ties a small secret (the identity file) to this OS account, so a copied
// file is useless elsewhere (v0.3 M15-B). Windows: DPAPI for the current
// user. Other systems return Kind::None here: Android wraps the file
// through the Android Keystore in Java (client/platform/android), and
// Linux, macOS and iOS keep it in the app's own folder (0600 on desktops).
namespace webspace::core {

enum class OsVaultKind { None, Dpapi };

OsVaultKind os_vault_kind();

// The protected blob, or empty when the OS refused (or there is no vault).
std::vector<uint8_t> os_vault_protect(std::span<const uint8_t> secret);

// The secret, or empty when the blob was made by another user or machine,
// or was changed.
std::vector<uint8_t> os_vault_unprotect(std::span<const uint8_t> blob);

}  // namespace webspace::core
