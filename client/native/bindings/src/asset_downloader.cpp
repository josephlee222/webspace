#include "asset_downloader.hpp"

#include <godot_cpp/core/class_db.hpp>

#include "core_bindings.hpp"
#include "godot_http.hpp"
#include "webspace/core/credentials.hpp"
#include "webspace/core/download.hpp"

using godot::D_METHOD;
using godot::Dictionary;
using godot::String;

namespace webspace {

void AssetDownloader::_bind_methods() {
    godot::ClassDB::bind_static_method("AssetDownloader", D_METHOD("set_credential", "origin", "path", "authorization"),
                                       &AssetDownloader::set_credential);
    godot::ClassDB::bind_static_method("AssetDownloader", D_METHOD("clear_credential", "origin", "path"),
                                       &AssetDownloader::clear_credential);
    godot::ClassDB::bind_method(D_METHOD("open", "cache_dir", "cap_mb"), &AssetDownloader::open, DEFVAL(0));
    godot::ClassDB::bind_method(D_METHOD("is_open"), &AssetDownloader::is_open);
    godot::ClassDB::bind_method(D_METHOD("close"), &AssetDownloader::close);
    godot::ClassDB::bind_method(
        D_METHOD("request", "url", "sha256", "bytes", "priority", "allowed_origins", "pin", "max_bytes"),
        &AssetDownloader::request, DEFVAL(String()), DEFVAL(0), DEFVAL(0), DEFVAL(godot::PackedStringArray()),
        DEFVAL(false), DEFVAL(0));
    godot::ClassDB::bind_method(D_METHOD("cancel", "ticket"), &AssetDownloader::cancel);
    godot::ClassDB::bind_method(D_METHOD("cancel_all"), &AssetDownloader::cancel_all);
    godot::ClassDB::bind_method(D_METHOD("pending"), &AssetDownloader::pending);
    godot::ClassDB::bind_method(D_METHOD("cached_path", "sha256"), &AssetDownloader::cached_path);
    godot::ClassDB::bind_method(D_METHOD("unpin", "sha256"), &AssetDownloader::unpin);
    godot::ClassDB::bind_method(D_METHOD("cache_bytes"), &AssetDownloader::cache_bytes);
    godot::ClassDB::bind_method(D_METHOD("clear_cache"), &AssetDownloader::clear_cache);
    godot::ClassDB::bind_method(D_METHOD("_emit_progress", "ticket", "received", "total"),
                                &AssetDownloader::emit_progress);
    godot::ClassDB::bind_method(D_METHOD("_emit_finished", "ticket", "result"), &AssetDownloader::emit_finished);

    ADD_SIGNAL(godot::MethodInfo("progress", godot::PropertyInfo(godot::Variant::INT, "ticket"),
                                 godot::PropertyInfo(godot::Variant::INT, "received"),
                                 godot::PropertyInfo(godot::Variant::INT, "total")));
    ADD_SIGNAL(godot::MethodInfo("finished", godot::PropertyInfo(godot::Variant::INT, "ticket"),
                                 godot::PropertyInfo(godot::Variant::DICTIONARY, "result")));
}

AssetDownloader::AssetDownloader() = default;

AssetDownloader::~AssetDownloader() {
    close();
}

void AssetDownloader::set_credential(const String& origin, const String& path, const String& authorization) {
    core::credentials::set(to_std(origin), to_std(path), to_std(authorization));
}

void AssetDownloader::clear_credential(const String& origin, const String& path) {
    core::credentials::clear(to_std(origin), to_std(path));
}

bool AssetDownloader::open(const String& cache_dir, int64_t cap_mb) {
    close();
    const uint64_t cap = cap_mb > 0 ? static_cast<uint64_t>(cap_mb) << 20 : core::kDefaultCacheCap;
    // std::filesystem::path from UTF-8 (u8path semantics) for non-ASCII
    // user folders on Windows.
    const std::string dir = to_std(cache_dir);
    cache_ = core::AssetCache::open(std::filesystem::path(std::u8string(dir.begin(), dir.end())), cap);
    if (!cache_) return false;
    transport_ = std::make_unique<GodotHttpTransport>();
    downloader_ = std::make_unique<core::Downloader>(*transport_, *cache_);
    alive_ = std::make_shared<std::atomic<bool>>(true);
    return true;
}

bool AssetDownloader::is_open() const {
    return downloader_ != nullptr;
}

void AssetDownloader::close() {
    if (alive_) alive_->store(false);
    downloader_.reset();  // cancels and joins workers
    transport_.reset();
    cache_.reset();
    alive_.reset();
}

int64_t AssetDownloader::request(const String& url, const String& sha256, int64_t bytes, int64_t priority,
                                 const godot::PackedStringArray& allowed_origins, bool pin, int64_t max_bytes) {
    if (!downloader_) return 0;
    const uint64_t self = get_instance_id();
    auto alive = alive_;
    // Post to the main thread unless this object is closing or gone.
    auto post = [self, alive](const godot::StringName& method, const godot::Variant& a, const godot::Variant& b,
                              const godot::Variant& c) {
        if (!alive->load()) return;
        godot::Object* obj = godot::ObjectDB::get_instance(self);
        if (!obj) return;
        if (c.get_type() == godot::Variant::NIL) {
            obj->call_deferred(method, a, b);
        } else {
            obj->call_deferred(method, a, b, c);
        }
    };

    core::DownloadRequest req;
    req.max_bytes = max_bytes > 0 ? static_cast<uint64_t>(max_bytes) : 0;
    core::UrlError ue = core::UrlError::None;
    auto u = core::Url::parse(to_std(url), &ue);
    if (!u) {
        static std::atomic<int64_t> bad_ticket{-1};
        const int64_t t = bad_ticket--;
        Dictionary r;
        r["ok"] = false;
        r["status"] = "bad_url";
        r["message"] = to_godot(core::to_string(ue));
        call_deferred("_emit_finished", t, r);
        return t;
    }
    req.url = std::move(*u);
    req.sha256 = to_std(sha256);
    req.bytes = bytes > 0 ? static_cast<uint64_t>(bytes) : 0;
    req.priority = static_cast<int>(priority);
    req.pin = pin;
    for (int64_t i = 0; i < allowed_origins.size(); ++i) req.allowed_origins.push_back(to_std(allowed_origins[i]));

    // Progress is coalesced by the core (every 256 KB), so posting each is cheap.
    req.on_progress = [post](const core::DownloadProgress& p) {
        post("_emit_progress", static_cast<int64_t>(p.ticket), static_cast<int64_t>(p.received),
             static_cast<int64_t>(p.total));
    };
    req.on_done = [post](const core::DownloadResult& r) {
        Dictionary d;
        d["ok"] = r.ok();
        d["status"] = to_godot(core::to_string(r.status));
        d["http_status"] = r.http_status;
        d["sha256"] = to_godot(r.sha256);
        d["path"] = to_godot(std::string(reinterpret_cast<const char*>(r.path.u8string().c_str())));
        d["bytes"] = static_cast<int64_t>(r.bytes);
        d["from_cache"] = r.from_cache;
        d["message"] = to_godot(r.message);
        post("_emit_finished", static_cast<int64_t>(r.ticket), d, godot::Variant());
    };
    return static_cast<int64_t>(downloader_->request(std::move(req)));
}

void AssetDownloader::cancel(int64_t ticket) {
    if (downloader_ && ticket > 0) downloader_->cancel(static_cast<core::Downloader::Ticket>(ticket));
}

void AssetDownloader::cancel_all() {
    if (downloader_) downloader_->cancel_all();
}

int64_t AssetDownloader::pending() const {
    return downloader_ ? static_cast<int64_t>(downloader_->pending()) : 0;
}

String AssetDownloader::cached_path(const String& sha256) {
    if (!cache_) return {};
    auto p = cache_->get(to_std(sha256));
    return p ? to_godot(std::string(reinterpret_cast<const char*>(p->u8string().c_str()))) : String();
}

void AssetDownloader::unpin(const String& sha256) {
    if (cache_) cache_->unpin(to_std(sha256));
}

int64_t AssetDownloader::cache_bytes() const {
    return cache_ ? static_cast<int64_t>(cache_->total_bytes()) : 0;
}

void AssetDownloader::clear_cache() {
    if (cache_) cache_->trim(0);
}

void AssetDownloader::emit_progress(int64_t ticket, int64_t received, int64_t total) {
    emit_signal("progress", ticket, received, total);
}

void AssetDownloader::emit_finished(int64_t ticket, const Dictionary& result) {
    emit_signal("finished", ticket, result);
}

}  // namespace webspace
