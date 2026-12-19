#pragma once
// Root identity (v0.3 M15): one random 32-byte root per person. Each
// server's Ed25519 seed is derived from it, so servers still can't link the
// same person by key, yet one secret backs up every identity:
//
//   seed(origin) = HKDF-SHA512(ikm = root, salt = none,
//                              info = "webspace/identity/1/" + origin)[0..32)
//
// The root is backed up as a 24-word recovery phrase (BIP-39 English list,
// 256 bits plus an 8-bit SHA-256 checksum) or as a password-protected .wsid
// file (Argon2id key, XChaCha20-Poly1305). Randomness comes from the caller
// (the platform's CSPRNG), so everything here is deterministic and testable.

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

#include "webspace/core/identity.hpp"

namespace webspace::core {

using Root = std::array<uint8_t, 32>;

// The prefix of the HKDF info string; the origin follows it.
inline constexpr std::string_view kSeedInfo = "webspace/identity/1/";

// The seed for one origin ("https://host" or "*" for the shared identity).
Identity::Seed derive_seed(const Root& root, std::string_view origin);

// --- Recovery phrase (BIP-39) -------------------------------------------

inline constexpr size_t kPhraseWords = 24;

const std::array<const char*, 2048>& bip39_english();

// The 24 words for root.
std::vector<std::string> phrase_from_root(const Root& root);

enum class PhraseError {
    None,
    WordCount,    // not 24 words
    UnknownWord,  // word_index is not on the list
    Checksum,     // every word is known but they don't fit together (a typo or a swap)
};
const char* to_string(PhraseError e);

struct PhraseResult {
    std::optional<Root> root;
    PhraseError error = PhraseError::None;
    size_t word_index = 0;  // the first unknown word
};

// Reads 24 words. Case and surrounding spaces are ignored, and a word's
// first four letters are enough (the list is unique in them).
PhraseResult root_from_phrase(std::span<const std::string> words);

// The list's index of word (full word or unique 4+ letter prefix), or -1.
int bip39_index(std::string_view word);

// Up to max words starting with prefix (lower case), in list order.
std::vector<std::string> bip39_suggest(std::string_view prefix, size_t max);

// --- Backup file (.wsid) -------------------------------------------------
//
//   "WSID" | version 1 | kdf 1 (Argon2id) | 0 0 | memory KiB (u32 LE) |
//   passes (u32 LE) | salt 16 | nonce 24 | mac 16 | sealed payload
//
// The 56-byte header is authenticated as additional data, so a changed
// cost or salt fails like a wrong password.

inline constexpr size_t kBackupSaltBytes = 16;
inline constexpr size_t kBackupNonceBytes = 24;
inline constexpr size_t kBackupRandomBytes = kBackupSaltBytes + kBackupNonceBytes;
inline constexpr size_t kBackupHeaderBytes = 56;
inline constexpr size_t kBackupMaxPayload = 1 << 20;

struct BackupCost {
    uint32_t memory_kib = 64 * 1024;  // 64 MiB: about half a second on a 2020 phone
    uint32_t passes = 3;
};
// What open_backup accepts, so a hostile file can't ask for gigabytes.
inline constexpr uint32_t kBackupMaxMemoryKib = 256 * 1024;
inline constexpr uint32_t kBackupMaxPasses = 10;

// random: kBackupRandomBytes from a CSPRNG (salt, then nonce). Returns an
// empty vector if payload is larger than kBackupMaxPayload or random is short.
std::vector<uint8_t> seal_backup(std::span<const uint8_t> payload, std::string_view password,
                                 std::span<const uint8_t> random, BackupCost cost = {});

enum class BackupError {
    None,
    NotBackup,      // not a .wsid file
    Version,        // a newer format this app can't read
    Cost,           // asks for more memory or passes than allowed
    WrongPassword,  // or a damaged file: the two can't be told apart
    OutOfMemory,
};
const char* to_string(BackupError e);

struct BackupResult {
    std::vector<uint8_t> payload;
    BackupError error = BackupError::None;
    bool ok() const { return error == BackupError::None; }
};

BackupResult open_backup(std::span<const uint8_t> file, std::string_view password);

}  // namespace webspace::core
