#pragma once
// Identity: the client's Ed25519 key for one origin (spec: Security,
// Identity). The 32-byte seed is the secret; the platform layer stores it
// (client/platform/identity.gd) and passes it in. Monocypher does the maths.

#include <array>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>

namespace webspace::core {

class Identity {
public:
    using Seed = std::array<uint8_t, 32>;
    using PublicKey = std::array<uint8_t, 32>;
    using Signature = std::array<uint8_t, 64>;

    explicit Identity(const Seed& seed);
    ~Identity();
    Identity(const Identity&) = delete;
    Identity& operator=(const Identity&) = delete;

    const PublicKey& public_key() const { return public_; }
    // base64url without padding, as wsd expects (43 characters).
    std::string public_key_text() const;
    Signature sign(std::span<const uint8_t> message) const;
    Signature sign(std::string_view message) const;

    static bool verify(const PublicKey& key, std::span<const uint8_t> message, const Signature& sig);

private:
    std::array<uint8_t, 64> secret_;  // Monocypher's expanded secret key
    PublicKey public_;
};

// base64url without padding (RFC 4648 section 5).
std::string base64url_encode(std::span<const uint8_t> data);
std::optional<std::string> base64url_decode(std::string_view text);

}  // namespace webspace::core
