#pragma once
// Handing one server's key from the app to a browser (docs/identity.md,
// "In a browser"). The browser shows its X25519 public key in a QR code; the
// app seals the key to it, so the server that carries the message can't read
// it, and nobody else can either:
//
//   "WSKH" | version 1 | 0 0 0 | sender's public key 32 | nonce 24 | mac 16 |
//   sealed payload
//
//   key = BLAKE2b-256("webspace/handover/1" | X25519 shared secret |
//                     sender's public key | receiver's public key)
//
// The 64-byte header and the context (the server's origin) are authenticated
// as additional data, so a message for one server doesn't open on another.
// Randomness comes from the caller.

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string_view>
#include <vector>

namespace webspace::core {

inline constexpr size_t kHandoverKeyBytes = 32;
inline constexpr size_t kHandoverNonceBytes = 24;
// A one-time secret key, then the nonce.
inline constexpr size_t kHandoverRandomBytes = kHandoverKeyBytes + kHandoverNonceBytes;
inline constexpr size_t kHandoverHeaderBytes = 64;
inline constexpr size_t kHandoverMaxPayload = 2048;

using HandoverKey = std::array<uint8_t, kHandoverKeyBytes>;

// The public key of a 32-byte secret from a CSPRNG.
HandoverKey handover_public_key(const HandoverKey& secret);

// Empty when the payload is too large, random is short, or `receiver` is no
// usable key.
std::vector<uint8_t> seal_handover(std::span<const uint8_t> payload, const HandoverKey& receiver,
                                   std::string_view context, std::span<const uint8_t> random);

// Nothing when it was sealed for another key or context, or was changed.
std::optional<std::vector<uint8_t>> open_handover(std::span<const uint8_t> message, const HandoverKey& secret,
                                                  std::string_view context);

}  // namespace webspace::core
