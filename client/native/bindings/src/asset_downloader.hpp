#pragma once
// AssetDownloader: GDScript front of core::Downloader + core::AssetCache.
//
//   var dl := AssetDownloader.new()
//   dl.open(Platform.asset_cache_dir())
//   dl.finished.connect(_on_finished)
//   var t := dl.request(scene.url, scene.sha256, scene.bytes, 10, manifest.allowed_origins, true)
//
// Downloads run on worker threads; progress and finished are emitted on the
// main thread (deferred), so handlers may touch the scene tree.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <atomic>
#include <memory>

#include "webspace/core/http.hpp"

namespace webspace::core {
class AssetCache;
class Downloader;
}  // namespace webspace::core

namespace webspace {


class AssetDownloader : public godot::RefCounted {
    GDCLASS(AssetDownloader, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    AssetDownloader();
    ~AssetDownloader() override;

    // Adds `authorization` to every request under `path` on `origin`, from
    // any downloader, navigator or room session (core/credentials.hpp): a
    // creator's draft. clear_credential with path "" forgets the origin's.
    static void set_credential(const godot::String& origin, const godot::String& path,
                               const godot::String& authorization);
    static void clear_credential(const godot::String& origin, const godot::String& path);

    // Opens the cache folder (created if missing). cap_mb 0 = default 2 GB.
    bool open(const godot::String& cache_dir, int64_t cap_mb = 0);
    bool is_open() const;
    void close();

    // Returns a ticket; finished(ticket, result) follows exactly once.
    // result: { ok, status, http_status, sha256, path, bytes, from_cache, message }
    int64_t request(const godot::String& url, const godot::String& sha256 = "", int64_t bytes = 0, int64_t priority = 0,
                    const godot::PackedStringArray& allowed_origins = {}, bool pin = false, int64_t max_bytes = 0);
    void cancel(int64_t ticket);
    void cancel_all();
    int64_t pending() const;

    // Cache queries (main thread is fine: cheap, no hashing).
    godot::String cached_path(const godot::String& sha256);
    void unpin(const godot::String& sha256);
    int64_t cache_bytes() const;
    void clear_cache();

private:
    void emit_progress(int64_t ticket, int64_t received, int64_t total);
    void emit_finished(int64_t ticket, const godot::Dictionary& result);

    std::unique_ptr<core::HttpTransport> transport_;
    std::unique_ptr<core::AssetCache> cache_;
    std::unique_ptr<core::Downloader> downloader_;
    // Set while closing: worker callbacks stop posting to the main thread.
    std::shared_ptr<std::atomic<bool>> alive_;
};

}  // namespace webspace
