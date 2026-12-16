#pragma once
// SHA-256 (FIPS 180-4), streaming. Used to check downloads against the
// manifest and to name files in the content-addressed AssetCache.

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>

namespace webspace::core {

class Sha256 {
public:
    using Digest = std::array<uint8_t, 32>;

    Sha256();
    void update(std::span<const uint8_t> data);
    void update(std::string_view data) {
        update(std::span(reinterpret_cast<const uint8_t*>(data.data()), data.size()));
    }
    // Finishes the hash. The object must be reset() before reuse.
    Digest finish();
    void reset();

    static Digest of(std::span<const uint8_t> data);
    static std::string hex(const Digest& d);
    // True for 64 hex digits (either case).
    static bool is_hex_digest(std::string_view s);

private:
    void block(const uint8_t* p);

    std::array<uint32_t, 8> h_{};
    std::array<uint8_t, 64> buf_{};
    size_t buf_len_ = 0;
    uint64_t total_ = 0;
};

}  // namespace webspace::core
