#pragma once
// AssetCache: downloaded space files, stored by content (spec: "Caching").
//
// Layout under the cache folder (the platform layer picks the folder):
//   objects/ab/ab12...ef   one file per sha256, named by its lower-case hex
//   partial/ab12...ef.part an interrupted download of a known hash (resumable)
//   partial/tmp-N          a download whose hash is not known yet
//   urls/<sha256(url)>     "hash etag" for assets the manifest gave no hash
//
// Writes are atomic: data goes to partial/, is hashed as it streams, and is
// renamed into objects/ only when the hash is right. A crash leaves at most a
// .part file, which the next download resumes. Least recently used objects
// are evicted once the total passes the cap; pinned objects (a scene being
// loaded) are never evicted. All methods are thread-safe.

#include <cstdint>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>

#include "webspace/core/sha256.hpp"

namespace webspace::core {

inline constexpr uint64_t kDefaultCacheCap = 2ull << 30;  // 2 GiB

class AssetCache {
public:
    // Opens (creating if needed) the cache at dir and scans it: corrupt or
    // stray files are removed, stale partials (older than a week) dropped.
    // Returns null if the folder cannot be created.
    static std::unique_ptr<AssetCache> open(const std::filesystem::path& dir, uint64_t cap_bytes = kDefaultCacheCap);

    // A file being written into the cache. Not thread-safe itself; one
    // download owns one Writer.
    class Writer {
    public:
        Writer(Writer&&) noexcept;
        Writer& operator=(Writer&&) noexcept;
        Writer(const Writer&) = delete;
        Writer& operator=(const Writer&) = delete;
        ~Writer();  // without commit(): keeps a resumable .part, drops a tmp file

        // Bytes already present when the writer opened (resume offset).
        uint64_t resumed_from() const { return resumed_; }
        uint64_t size() const { return size_; }
        bool write(std::span<const uint8_t> data);
        bool write(std::string_view data) {
            return write({reinterpret_cast<const uint8_t*>(data.data()), data.size()});
        }
        // Drops what was written so far and starts again at 0 (the server
        // ignored a Range request).
        bool restart();
        // Verifies the hash and moves the file into objects/. Returns the
        // lower-case hex hash, or nothing on a mismatch or I/O error (the
        // partial file is deleted, since it is wrong).
        std::optional<std::string> commit();

    private:
        friend class AssetCache;
        Writer() = default;
        void close_and_keep();

        AssetCache* cache_ = nullptr;
        std::filesystem::path path_;
        std::string expected_;  // empty when unknown
        std::ofstream out_;
        Sha256 hash_;
        uint64_t size_ = 0;
        uint64_t resumed_ = 0;
        bool done_ = false;
        bool failed_ = false;
    };

    // Starts a write. With an expected hash an existing .part is resumed
    // (its bytes re-hashed); without one, a fresh temporary file is used.
    // One writer per hash at a time: the Downloader joins duplicate requests.
    std::optional<Writer> writer(std::string_view expected_hex = {});

    // Convenience: writes a whole buffer. Returns the hex hash.
    std::optional<std::string> put(std::span<const uint8_t> data, std::string_view expected_hex = {});

    bool contains(std::string_view hex) const;
    // The object's path, marking it as recently used; nothing if absent.
    // A file whose size no longer matches the index is treated as corrupt
    // and removed.
    std::optional<std::filesystem::path> get(std::string_view hex);
    // Re-hashes the stored file; removes it and returns false on mismatch.
    bool verify(std::string_view hex);
    bool remove(std::string_view hex);

    // Pinned objects are never evicted. Counted: pin twice, unpin twice.
    void pin(std::string_view hex);
    void unpin(std::string_view hex);

    // Assets without a manifest hash are looked up by URL.
    struct Alias {
        std::string hash;
        std::string etag;
    };
    void set_alias(std::string_view url, const Alias& alias);
    std::optional<Alias> alias(std::string_view url) const;

    uint64_t total_bytes() const;
    uint64_t cap_bytes() const { return cap_; }
    size_t object_count() const;
    // Size of a resumable partial download, 0 if none.
    uint64_t partial_bytes(std::string_view hex) const;
    // Evicts least recently used, unpinned objects until total <= cap.
    void trim(uint64_t cap);

    const std::filesystem::path& dir() const { return dir_; }

private:
    struct Entry {
        uint64_t bytes = 0;
        uint64_t last_use = 0;  // monotonic tick; seeded from file mtimes
        int pins = 0;
    };

    AssetCache(std::filesystem::path dir, uint64_t cap);
    void scan();
    std::filesystem::path object_path(std::string_view hex) const;
    std::filesystem::path part_path(std::string_view hex) const;
    std::filesystem::path alias_path(std::string_view url) const;
    // Called by Writer::commit with the verified file.
    bool adopt(const std::filesystem::path& from, const std::string& hex, uint64_t bytes);
    void trim_locked(uint64_t cap);
    void erase_locked(const std::string& hex);

    std::filesystem::path dir_;
    uint64_t cap_;
    mutable std::mutex mu_;
    std::unordered_map<std::string, Entry> entries_;
    uint64_t total_ = 0;
    uint64_t tick_ = 0;
    uint64_t tmp_counter_ = 0;
};

}  // namespace webspace::core
