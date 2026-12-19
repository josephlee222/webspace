#include <catch2/catch_test_macros.hpp>

#include <sstream>
#include <string>
#include <vector>

#include "webspace/core/root_identity.hpp"
#include "webspace/core/sha256.hpp"

using namespace webspace::core;

namespace {
std::vector<uint8_t> unhex(std::string_view s) {
    std::vector<uint8_t> out(s.size() / 2);
    for (size_t i = 0; i < out.size(); ++i)
        out[i] = static_cast<uint8_t>(std::stoi(std::string(s.substr(2 * i, 2)), nullptr, 16));
    return out;
}

Root root_of(std::string_view h) {
    Root r{};
    const auto v = unhex(h);
    std::copy(v.begin(), v.end(), r.begin());
    return r;
}

std::vector<std::string> split(const std::string& s) {
    std::istringstream in(s);
    std::vector<std::string> out;
    for (std::string w; in >> w;) out.push_back(w);
    return out;
}

std::string join(const std::vector<std::string>& words) {
    std::string out;
    for (const auto& w : words) out += (out.empty() ? "" : " ") + w;
    return out;
}

Root counting_root() {
    Root r{};
    for (size_t i = 0; i < r.size(); ++i) r[i] = static_cast<uint8_t>(i);
    return r;
}
}  // namespace

// Vectors from Python's hmac/hashlib (RFC 5869 HKDF over SHA-512).
TEST_CASE("Server seeds are HKDF-SHA512 of the root", "[root_identity]") {
    const Root root = counting_root();
    const auto a = derive_seed(root, "https://example.org");
    REQUIRE(std::vector<uint8_t>(a.begin(), a.end()) ==
            unhex("d25606cd76904949d6cace90de8705737527e6fce6b68aaa86402a51f031dfed"));
    const auto shared = derive_seed(root, "*");
    REQUIRE(std::vector<uint8_t>(shared.begin(), shared.end()) ==
            unhex("1d965245c2ddbb942c5cd6fda2e3b4e79de3a0fe3188fc5b4e8fb0d6e7b0e259"));
    REQUIRE(derive_seed(root, "https://example.org") == a);
    REQUIRE(derive_seed(root, "https://example.com") != a);
}

TEST_CASE("Word list is the BIP-39 English list", "[root_identity]") {
    const auto& list = bip39_english();
    Sha256 h;
    for (const char* w : list) {
        h.update(std::string_view(w));
        h.update(std::string_view("\n"));
    }
    REQUIRE(Sha256::hex(h.finish()) == "2f5eed53a4727b4bf8880d8f3f199efc90e58503646d9ff8eff3a2ed3b24dbda");
}

// Trezor's BIP-39 vectors for 256-bit entropy.
TEST_CASE("Recovery phrase matches the BIP-39 vectors", "[root_identity]") {
    const std::pair<const char*, const char*> vectors[] = {
        {"0000000000000000000000000000000000000000000000000000000000000000",
         "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon "
         "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon art"},
        {"7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f7f",
         "legal winner thank year wave sausage worth useful legal winner thank year wave sausage worth useful "
         "legal winner thank year wave sausage worth title"},
        {"8080808080808080808080808080808080808080808080808080808080808080",
         "letter advice cage absurd amount doctor acoustic avoid letter advice cage absurd amount doctor acoustic "
         "avoid letter advice cage absurd amount doctor acoustic bless"},
        {"ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
         "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo vote"},
    };
    for (const auto& [entropy, phrase] : vectors) {
        const Root root = root_of(entropy);
        REQUIRE(join(phrase_from_root(root)) == phrase);
        const auto back = root_from_phrase(split(phrase));
        REQUIRE(back.error == PhraseError::None);
        REQUIRE(*back.root == root);
    }
}

TEST_CASE("Phrase reading forgives case, spaces and long words cut to four letters", "[root_identity]") {
    const Root root = counting_root();
    auto words = phrase_from_root(root);
    for (auto& w : words) w = " " + (w.size() > 4 ? w.substr(0, 4) : w) + " ";
    words[0][1] = static_cast<char>(words[0][1] - 'a' + 'A');
    const auto r = root_from_phrase(words);
    REQUIRE(r.error == PhraseError::None);
    REQUIRE(*r.root == root);
    REQUIRE(bip39_index("ABANDON") == 0);
    REQUIRE(bip39_index("aban") == 0);
    REQUIRE(bip39_index("aba") == -1);  // three letters must be a whole word
    REQUIRE(bip39_index("act") == 19);
    REQUIRE(bip39_index("zoo") == 2047);
    REQUIRE(bip39_index("abandonx") == -1);
    REQUIRE(bip39_suggest("zo", 5) == std::vector<std::string>{"zone", "zoo"});
    REQUIRE(bip39_suggest("ab", 3) == std::vector<std::string>{"abandon", "ability", "able"});
    REQUIRE(bip39_suggest("qz", 3).empty());
}

TEST_CASE("Phrase reading names what is wrong", "[root_identity]") {
    auto words = phrase_from_root(counting_root());
    auto short_list = words;
    short_list.pop_back();
    REQUIRE(root_from_phrase(short_list).error == PhraseError::WordCount);
    auto typo = words;
    typo[5] = "qqqq";
    const auto t = root_from_phrase(typo);
    REQUIRE(t.error == PhraseError::UnknownWord);
    REQUIRE(t.word_index == 5);
    auto swapped = words;
    std::swap(swapped[0], swapped[1]);
    if (swapped != words) REQUIRE(root_from_phrase(swapped).error == PhraseError::Checksum);
}

// Vector from argon2-cffi (Argon2id v19) and PyNaCl
// (crypto_aead_xchacha20poly1305_ietf_encrypt), laid out as header | mac | text.
TEST_CASE("Backup file matches an independent Argon2id + XChaCha20-Poly1305", "[root_identity]") {
    const std::string payload = R"({"root":"test"})";
    std::vector<uint8_t> random;
    for (int i = 100; i < 140; ++i) random.push_back(static_cast<uint8_t>(i));
    const auto file = seal_backup({reinterpret_cast<const uint8_t*>(payload.data()), payload.size()}, "correct horse",
                                  random, BackupCost{64, 2});
    REQUIRE(file == unhex("575349440101000040000000020000006465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f"
                          "808182838485868788898a8bf8e1ba97bcde1af3031321713aa69c1a7da457be8044bb264d4bd2ab89a90e"));
    const auto back = open_backup(file, "correct horse");
    REQUIRE(back.ok());
    REQUIRE(std::string(back.payload.begin(), back.payload.end()) == payload);
}

TEST_CASE("Backup file refuses wrong passwords, damage and hostile costs", "[root_identity]") {
    const std::vector<uint8_t> payload = {1, 2, 3};
    const std::vector<uint8_t> random(kBackupRandomBytes, 7);
    const auto file = seal_backup(payload, "pw", random, BackupCost{64, 1});
    REQUIRE(file.size() == kBackupHeaderBytes + 16 + 3);
    REQUIRE(open_backup(file, "PW").error == BackupError::WrongPassword);

    auto damaged = file;
    damaged.back() ^= 1;
    REQUIRE(open_backup(damaged, "pw").error == BackupError::WrongPassword);

    auto cheaper = file;  // the cost is authenticated: lowering it fails
    cheaper[12] = 1;
    cheaper[8] = 32;
    REQUIRE(open_backup(cheaper, "pw").error == BackupError::WrongPassword);

    auto greedy = file;
    greedy[10] = 0x10;  // 1 GiB
    REQUIRE(open_backup(greedy, "pw").error == BackupError::Cost);

    auto newer = file;
    newer[4] = 2;
    REQUIRE(open_backup(newer, "pw").error == BackupError::Version);
    REQUIRE(open_backup(std::vector<uint8_t>(10, 0), "pw").error == BackupError::NotBackup);

    REQUIRE(seal_backup(payload, "pw", std::vector<uint8_t>(5, 0)).empty());
    REQUIRE(seal_backup(std::vector<uint8_t>(kBackupMaxPayload + 1), "pw", random).empty());
}
