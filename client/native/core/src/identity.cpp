#include "webspace/core/identity.hpp"

#include <cstring>

extern "C" {
#include "monocypher-ed25519.h"
#include "monocypher.h"
}

namespace webspace::core {

Identity::Identity(const Seed& seed) {
    // crypto_ed25519_key_pair wipes the seed it is given: pass a copy.
    uint8_t s[32];
    std::memcpy(s, seed.data(), 32);
    crypto_ed25519_key_pair(secret_.data(), public_.data(), s);
}

Identity::~Identity() {
    crypto_wipe(secret_.data(), secret_.size());
}

std::string Identity::public_key_text() const {
    return base64url_encode(public_);
}

Identity::Signature Identity::sign(std::span<const uint8_t> message) const {
    Signature sig;
    crypto_ed25519_sign(sig.data(), secret_.data(), message.data(), message.size());
    return sig;
}

Identity::Signature Identity::sign(std::string_view message) const {
    return sign(std::span(reinterpret_cast<const uint8_t*>(message.data()), message.size()));
}

bool Identity::verify(const PublicKey& key, std::span<const uint8_t> message, const Signature& sig) {
    return crypto_ed25519_check(sig.data(), key.data(), message.data(), message.size()) == 0;
}

namespace {
constexpr char kAlphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

int value_of(char c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '-') return 62;
    if (c == '_') return 63;
    return -1;
}
}  // namespace

std::string base64url_encode(std::span<const uint8_t> data) {
    std::string out;
    out.reserve((data.size() * 4 + 2) / 3);
    size_t i = 0;
    for (; i + 3 <= data.size(); i += 3) {
        const uint32_t v = (uint32_t{data[i]} << 16) | (uint32_t{data[i + 1]} << 8) | data[i + 2];
        out += kAlphabet[(v >> 18) & 63];
        out += kAlphabet[(v >> 12) & 63];
        out += kAlphabet[(v >> 6) & 63];
        out += kAlphabet[v & 63];
    }
    if (const size_t rest = data.size() - i; rest > 0) {
        uint32_t v = uint32_t{data[i]} << 16;
        if (rest == 2) v |= uint32_t{data[i + 1]} << 8;
        out += kAlphabet[(v >> 18) & 63];
        out += kAlphabet[(v >> 12) & 63];
        if (rest == 2) out += kAlphabet[(v >> 6) & 63];
    }
    return out;
}

std::optional<std::string> base64url_decode(std::string_view text) {
    if (text.size() % 4 == 1) return std::nullopt;
    std::string out;
    out.reserve(text.size() * 3 / 4);
    uint32_t acc = 0;
    int bits = 0;
    for (const char c : text) {
        const int v = value_of(c);
        if (v < 0) return std::nullopt;
        acc = (acc << 6) | static_cast<uint32_t>(v);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out += static_cast<char>((acc >> bits) & 0xFF);
        }
    }
    // Leftover bits must be zero (canonical encoding).
    if (bits > 0 && (acc & ((1u << bits) - 1)) != 0) return std::nullopt;
    return out;
}

}  // namespace webspace::core
