#include "webspace/core/handover.hpp"

#include <algorithm>
#include <cstring>

extern "C" {
#include "monocypher.h"
}

namespace webspace::core {

namespace {

constexpr uint8_t kMagic[4] = {'W', 'S', 'K', 'H'};
constexpr uint8_t kVersion = 1;
constexpr size_t kPublicAt = 8;
constexpr size_t kNonceAt = kPublicAt + kHandoverKeyBytes;
constexpr size_t kMacBytes = 16;
constexpr std::string_view kKeyInfo = "webspace/handover/1";

const uint8_t* bytes_of(std::string_view s) {
    return reinterpret_cast<const uint8_t*>(s.data());
}

// False for a public key that gives every secret the same shared secret.
bool message_key(uint8_t key[32], const HandoverKey& secret, const uint8_t* theirs, const uint8_t* sender,
                 const uint8_t* receiver) {
    uint8_t shared[32];
    crypto_x25519(shared, secret.data(), theirs);
    const uint8_t zero[32] = {};
    const bool usable = crypto_verify32(shared, zero) != 0;
    crypto_blake2b_ctx ctx;
    crypto_blake2b_init(&ctx, 32);
    crypto_blake2b_update(&ctx, bytes_of(kKeyInfo), kKeyInfo.size());
    crypto_blake2b_update(&ctx, shared, sizeof shared);
    crypto_blake2b_update(&ctx, sender, kHandoverKeyBytes);
    crypto_blake2b_update(&ctx, receiver, kHandoverKeyBytes);
    crypto_blake2b_final(&ctx, key);
    crypto_wipe(shared, sizeof shared);
    return usable;
}

std::vector<uint8_t> additional_data(const uint8_t* header, std::string_view context) {
    std::vector<uint8_t> ad(header, header + kHandoverHeaderBytes);
    ad.insert(ad.end(), context.begin(), context.end());
    return ad;
}

}  // namespace

HandoverKey handover_public_key(const HandoverKey& secret) {
    HandoverKey out;
    crypto_x25519_public_key(out.data(), secret.data());
    return out;
}

std::vector<uint8_t> seal_handover(std::span<const uint8_t> payload, const HandoverKey& receiver,
                                   std::string_view context, std::span<const uint8_t> random) {
    if (payload.size() > kHandoverMaxPayload || random.size() < kHandoverRandomBytes) return {};
    HandoverKey once;
    std::copy_n(random.begin(), once.size(), once.begin());
    const HandoverKey sender = handover_public_key(once);
    uint8_t key[32];
    const bool usable = message_key(key, once, receiver.data(), sender.data(), receiver.data());
    crypto_wipe(once.data(), once.size());
    if (!usable) return {};
    std::vector<uint8_t> out(kHandoverHeaderBytes + kMacBytes + payload.size());
    uint8_t* h = out.data();
    std::memcpy(h, kMagic, sizeof kMagic);
    h[4] = kVersion;
    std::memcpy(h + kPublicAt, sender.data(), sender.size());
    std::memcpy(h + kNonceAt, random.data() + kHandoverKeyBytes, kHandoverNonceBytes);
    const auto ad = additional_data(h, context);
    crypto_aead_lock(h + kHandoverHeaderBytes + kMacBytes, h + kHandoverHeaderBytes, key, h + kNonceAt, ad.data(),
                     ad.size(), payload.data(), payload.size());
    crypto_wipe(key, sizeof key);
    return out;
}

std::optional<std::vector<uint8_t>> open_handover(std::span<const uint8_t> message, const HandoverKey& secret,
                                                  std::string_view context) {
    constexpr size_t kOverhead = kHandoverHeaderBytes + kMacBytes;
    if (message.size() < kOverhead || message.size() > kOverhead + kHandoverMaxPayload) return std::nullopt;
    const uint8_t* h = message.data();
    if (std::memcmp(h, kMagic, sizeof kMagic) != 0 || h[4] != kVersion) return std::nullopt;
    const HandoverKey receiver = handover_public_key(secret);
    uint8_t key[32];
    if (!message_key(key, secret, h + kPublicAt, h + kPublicAt, receiver.data())) return std::nullopt;
    const auto ad = additional_data(h, context);
    std::vector<uint8_t> out(message.size() - kOverhead);
    const int bad = crypto_aead_unlock(out.data(), h + kHandoverHeaderBytes, key, h + kNonceAt, ad.data(), ad.size(),
                                       h + kOverhead, out.size());
    crypto_wipe(key, sizeof key);
    if (bad != 0) return std::nullopt;
    return out;
}

}  // namespace webspace::core
