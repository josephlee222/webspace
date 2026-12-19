#include "webspace/core/root_identity.hpp"

#include <algorithm>
#include <cstring>
#include <memory>
#include <new>

#include "webspace/core/sha256.hpp"

extern "C" {
#include "monocypher-ed25519.h"
#include "monocypher.h"
}

namespace webspace::core {

Identity::Seed derive_seed(const Root& root, std::string_view origin) {
    std::string info(kSeedInfo);
    info.append(origin);
    Identity::Seed seed;
    crypto_sha512_hkdf(seed.data(), seed.size(), root.data(), root.size(), nullptr, 0,
                       reinterpret_cast<const uint8_t*>(info.data()), info.size());
    return seed;
}

// --- Recovery phrase ------------------------------------------------------

namespace {

// 8 checksum bits: the first byte of SHA-256(root).
uint8_t phrase_checksum(const Root& root) {
    return Sha256::of(root)[0];
}

std::string lower_trimmed(std::string_view w) {
    size_t a = 0;
    size_t b = w.size();
    while (a < b && static_cast<unsigned char>(w[a]) <= ' ') ++a;
    while (b > a && static_cast<unsigned char>(w[b - 1]) <= ' ') --b;
    std::string out(w.substr(a, b - a));
    for (char& c : out) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return out;
}

}  // namespace

std::vector<std::string> phrase_from_root(const Root& root) {
    // 256 bits of root then 8 of checksum = 24 groups of 11 bits.
    std::array<uint8_t, 33> bits{};
    std::copy(root.begin(), root.end(), bits.begin());
    bits[32] = phrase_checksum(root);
    std::vector<std::string> words;
    words.reserve(kPhraseWords);
    const auto& list = bip39_english();
    for (size_t i = 0; i < kPhraseWords; ++i) {
        uint32_t v = 0;
        for (size_t b = 0; b < 11; ++b) {
            const size_t bit = i * 11 + b;
            v = (v << 1) | ((bits[bit / 8] >> (7 - bit % 8)) & 1u);
        }
        words.emplace_back(list[v]);
    }
    return words;
}

int bip39_index(std::string_view word) {
    const std::string w = lower_trimmed(word);
    if (w.size() < 3) return -1;  // "act", "add", "age" ... are whole words of 3
    const auto& list = bip39_english();
    // The list is sorted: binary search for the first word >= w.
    const auto it = std::lower_bound(list.begin(), list.end(), w,
                                     [](const char* a, const std::string& b) { return std::strcmp(a, b.c_str()) < 0; });
    if (it == list.end()) return -1;
    const std::string_view found(*it);
    if (found == w) return static_cast<int>(it - list.begin());
    // A prefix of 4 letters or more names one word.
    if (w.size() >= 4 && found.substr(0, w.size()) == w) return static_cast<int>(it - list.begin());
    return -1;
}

std::vector<std::string> bip39_suggest(std::string_view prefix, size_t max) {
    std::vector<std::string> out;
    const std::string p = lower_trimmed(prefix);
    if (p.empty() || max == 0) return out;
    const auto& list = bip39_english();
    auto it = std::lower_bound(list.begin(), list.end(), p,
                               [](const char* a, const std::string& b) { return std::strcmp(a, b.c_str()) < 0; });
    for (; it != list.end() && out.size() < max; ++it) {
        const std::string_view w(*it);
        if (w.substr(0, p.size()) != p) break;
        out.emplace_back(w);
    }
    return out;
}

PhraseResult root_from_phrase(std::span<const std::string> words) {
    PhraseResult r;
    if (words.size() != kPhraseWords) {
        r.error = PhraseError::WordCount;
        return r;
    }
    std::array<uint8_t, 33> bits{};
    for (size_t i = 0; i < kPhraseWords; ++i) {
        const int idx = bip39_index(words[i]);
        if (idx < 0) {
            r.error = PhraseError::UnknownWord;
            r.word_index = i;
            return r;
        }
        for (size_t b = 0; b < 11; ++b) {
            if ((static_cast<uint32_t>(idx) >> (10 - b)) & 1u) {
                const size_t bit = i * 11 + b;
                bits[bit / 8] |= static_cast<uint8_t>(1u << (7 - bit % 8));
            }
        }
    }
    Root root;
    std::copy(bits.begin(), bits.begin() + 32, root.begin());
    if (phrase_checksum(root) != bits[32]) {
        crypto_wipe(root.data(), root.size());
        r.error = PhraseError::Checksum;
        return r;
    }
    r.root = root;
    crypto_wipe(root.data(), root.size());
    crypto_wipe(bits.data(), bits.size());
    return r;
}

const char* to_string(PhraseError e) {
    switch (e) {
        case PhraseError::None:
            return "none";
        case PhraseError::WordCount:
            return "word_count";
        case PhraseError::UnknownWord:
            return "unknown_word";
        case PhraseError::Checksum:
            return "checksum";
    }
    return "unknown";
}

// --- Backup file ----------------------------------------------------------

namespace {

constexpr uint8_t kMagic[4] = {'W', 'S', 'I', 'D'};
constexpr uint8_t kVersion = 1;
constexpr uint8_t kKdfArgon2id = 1;

void put_u32(uint8_t* p, uint32_t v) {
    for (int i = 0; i < 4; ++i) p[i] = static_cast<uint8_t>(v >> (8 * i));
}

uint32_t get_u32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) | static_cast<uint32_t>(p[1]) << 8 | static_cast<uint32_t>(p[2]) << 16 |
           static_cast<uint32_t>(p[3]) << 24;
}

// The 32-byte key for password and salt, or false when the work area
// can't be had.
bool backup_key(uint8_t key[32], std::string_view password, const uint8_t* salt, BackupCost cost) {
    std::unique_ptr<uint8_t[]> work(new (std::nothrow) uint8_t[static_cast<size_t>(cost.memory_kib) * 1024]);
    if (!work) return false;
    crypto_argon2_config config{};
    config.algorithm = CRYPTO_ARGON2_ID;
    config.nb_blocks = cost.memory_kib;
    config.nb_passes = cost.passes;
    config.nb_lanes = 1;
    crypto_argon2_inputs inputs{};
    inputs.pass = reinterpret_cast<const uint8_t*>(password.data());
    inputs.pass_size = static_cast<uint32_t>(password.size());
    inputs.salt = salt;
    inputs.salt_size = static_cast<uint32_t>(kBackupSaltBytes);
    crypto_argon2(key, 32, work.get(), config, inputs, crypto_argon2_no_extras);
    crypto_wipe(work.get(), static_cast<size_t>(cost.memory_kib) * 1024);
    return true;
}

}  // namespace

std::vector<uint8_t> seal_backup(std::span<const uint8_t> payload, std::string_view password,
                                 std::span<const uint8_t> random, BackupCost cost) {
    if (payload.size() > kBackupMaxPayload || random.size() < kBackupRandomBytes || cost.memory_kib < 8 ||
        cost.passes < 1) {
        return {};
    }
    std::vector<uint8_t> out(kBackupHeaderBytes + 16 + payload.size());
    uint8_t* h = out.data();
    std::memcpy(h, kMagic, 4);
    h[4] = kVersion;
    h[5] = kKdfArgon2id;
    h[6] = h[7] = 0;
    put_u32(h + 8, cost.memory_kib);
    put_u32(h + 12, cost.passes);
    std::memcpy(h + 16, random.data(), kBackupSaltBytes);
    std::memcpy(h + 32, random.data() + kBackupSaltBytes, kBackupNonceBytes);
    uint8_t key[32];
    if (!backup_key(key, password, h + 16, cost)) return {};
    crypto_aead_lock(out.data() + kBackupHeaderBytes + 16, out.data() + kBackupHeaderBytes, key, h + 32, h,
                     kBackupHeaderBytes, payload.data(), payload.size());
    crypto_wipe(key, sizeof key);
    return out;
}

BackupResult open_backup(std::span<const uint8_t> file, std::string_view password) {
    BackupResult r;
    if (file.size() < kBackupHeaderBytes + 16 || std::memcmp(file.data(), kMagic, 4) != 0) {
        r.error = BackupError::NotBackup;
        return r;
    }
    const uint8_t* h = file.data();
    if (h[4] != kVersion || h[5] != kKdfArgon2id) {
        r.error = BackupError::Version;
        return r;
    }
    const BackupCost cost{get_u32(h + 8), get_u32(h + 12)};
    if (cost.memory_kib < 8 || cost.memory_kib > kBackupMaxMemoryKib || cost.passes < 1 ||
        cost.passes > kBackupMaxPasses) {
        r.error = BackupError::Cost;
        return r;
    }
    const size_t size = file.size() - kBackupHeaderBytes - 16;
    if (size > kBackupMaxPayload) {
        r.error = BackupError::NotBackup;
        return r;
    }
    uint8_t key[32];
    if (!backup_key(key, password, h + 16, cost)) {
        r.error = BackupError::OutOfMemory;
        return r;
    }
    r.payload.resize(size);
    const int bad = crypto_aead_unlock(r.payload.data(), h + kBackupHeaderBytes, key, h + 32, h, kBackupHeaderBytes,
                                       h + kBackupHeaderBytes + 16, size);
    crypto_wipe(key, sizeof key);
    if (bad != 0) {
        r.payload.clear();
        r.error = BackupError::WrongPassword;
    }
    return r;
}

const char* to_string(BackupError e) {
    switch (e) {
        case BackupError::None:
            return "none";
        case BackupError::NotBackup:
            return "not_backup";
        case BackupError::Version:
            return "version";
        case BackupError::Cost:
            return "cost";
        case BackupError::WrongPassword:
            return "wrong_password";
        case BackupError::OutOfMemory:
            return "out_of_memory";
    }
    return "unknown";
}

}  // namespace webspace::core
