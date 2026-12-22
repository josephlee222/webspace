#include "places_store.hpp"

#include <chrono>
#include <godot_cpp/core/class_db.hpp>

#include "core_bindings.hpp"

using namespace godot;

namespace webspace {

namespace {

// In a browser files are in memory and belong to the main thread, and Godot
// copies them to the browser's storage between its frames. A thread's write
// would change files under that copy, which then fails.
#ifdef __EMSCRIPTEN__
constexpr bool kSaveOnThread = false;
#else
constexpr bool kSaveOnThread = true;
#endif

int64_t now_seconds() {
    using namespace std::chrono;
    return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
}

Dictionary entry(const core::HistoryEntry& e) {
    Dictionary d;
    d["address"] = to_godot(e.address);
    d["title"] = to_godot(e.title);
    d["thumbnail"] = to_godot(e.thumbnail);
    d["last_visit"] = e.last_visit;
    d["visits"] = e.visits;
    return d;
}

}  // namespace

void PlacesStore::_bind_methods() {
    ClassDB::bind_method(D_METHOD("open", "path"), &PlacesStore::open);
    ClassDB::bind_method(D_METHOD("flush"), &PlacesStore::flush);
    ClassDB::bind_method(D_METHOD("can_save"), &PlacesStore::can_save);
    ClassDB::bind_method(D_METHOD("visit", "address", "title", "thumbnail"), &PlacesStore::visit);
    ClassDB::bind_method(D_METHOD("remove_history", "address"), &PlacesStore::remove_history);
    ClassDB::bind_method(D_METHOD("clear_history"), &PlacesStore::clear_history);
    ClassDB::bind_method(D_METHOD("history", "limit"), &PlacesStore::history);
    ClassDB::bind_method(D_METHOD("search_history", "query", "limit"), &PlacesStore::search_history);
    ClassDB::bind_method(D_METHOD("find_history", "address"), &PlacesStore::find_history);
    ClassDB::bind_method(D_METHOD("history_size"), &PlacesStore::history_size);
    ClassDB::bind_method(D_METHOD("add_bookmark", "address", "title"), &PlacesStore::add_bookmark);
    ClassDB::bind_method(D_METHOD("remove_bookmark", "address"), &PlacesStore::remove_bookmark);
    ClassDB::bind_method(D_METHOD("rename_bookmark", "address", "title"), &PlacesStore::rename_bookmark);
    ClassDB::bind_method(D_METHOD("move_bookmark", "from", "to"), &PlacesStore::move_bookmark);
    ClassDB::bind_method(D_METHOD("is_bookmarked", "address"), &PlacesStore::is_bookmarked);
    ClassDB::bind_method(D_METHOD("bookmarks"), &PlacesStore::bookmarks);
    ClassDB::bind_method(D_METHOD("suggest", "query", "limit"), &PlacesStore::suggest);
    ClassDB::bind_method(D_METHOD("take_orphan_thumbnails"), &PlacesStore::take_orphan_thumbnails);
    ClassDB::bind_static_method("PlacesStore", D_METHOD("history_key", "address"), &PlacesStore::history_key);
    ClassDB::bind_method(D_METHOD("_save_now"), &PlacesStore::_save_now);
    ADD_SIGNAL(MethodInfo("changed"));
}

PlacesStore::~PlacesStore() {
    if (saver_ && save_queued_ && places_.can_save()) saver_->submit(places_.to_json());
    saver_.reset();  // finishes the last write
}

String PlacesStore::open(const String& path) {
    saver_.reset();
    storage_ = std::make_shared<core::FilePlacesStorage>(to_path(path));
    auto loaded = places_.load(*storage_);
    saver_ = std::make_unique<core::PlacesSaver>(storage_, kSaveOnThread);
    emit_signal("changed");
    switch (loaded) {
        case core::Places::Loaded::Fresh:
            return "fresh";
        case core::Places::Loaded::Ok:
            return "ok";
        case core::Places::Loaded::Corrupt:
            return "corrupt";
        case core::Places::Loaded::TooNew:
            return "too_new";
    }
    return "ok";
}

bool PlacesStore::flush() {
    if (save_queued_) _save_now();
    return saver_ ? saver_->flush() : true;
}

void PlacesStore::changed() {
    if (saver_ && places_.can_save() && !save_queued_) {
        save_queued_ = true;
        call_deferred("_save_now");
    }
    emit_signal("changed");
}

void PlacesStore::_save_now() {
    if (!save_queued_) return;
    save_queued_ = false;
    if (saver_ && places_.can_save()) saver_->submit(places_.to_json());
}

void PlacesStore::visit(const String& address, const String& title, const String& thumbnail) {
    places_.visit(to_std(address), to_std(title), to_std(thumbnail), now_seconds());
    changed();
}

bool PlacesStore::remove_history(const String& address) {
    if (!places_.remove_history(to_std(address))) return false;
    changed();
    return true;
}

void PlacesStore::clear_history() {
    places_.clear_history();
    changed();
}

Array PlacesStore::history(int64_t limit) const {
    Array out;
    for (const auto& e : places_.history()) {
        if (out.size() >= limit) break;
        out.push_back(entry(e));
    }
    return out;
}

Array PlacesStore::search_history(const String& query, int64_t limit) const {
    Array out;
    for (const auto* e : places_.search_history(to_std(query), static_cast<size_t>(std::max<int64_t>(0, limit)))) {
        out.push_back(entry(*e));
    }
    return out;
}

Dictionary PlacesStore::find_history(const String& address) const {
    const auto* e = places_.find_history(to_std(address));
    return e ? entry(*e) : Dictionary();
}

bool PlacesStore::add_bookmark(const String& address, const String& title) {
    if (!places_.add_bookmark(to_std(address), to_std(title), now_seconds())) return false;
    changed();
    return true;
}

bool PlacesStore::remove_bookmark(const String& address) {
    if (!places_.remove_bookmark(to_std(address))) return false;
    changed();
    return true;
}

bool PlacesStore::rename_bookmark(const String& address, const String& title) {
    if (!places_.rename_bookmark(to_std(address), to_std(title))) return false;
    changed();
    return true;
}

bool PlacesStore::move_bookmark(int64_t from, int64_t to) {
    if (from < 0 || to < 0 || !places_.move_bookmark(static_cast<size_t>(from), static_cast<size_t>(to))) return false;
    changed();
    return true;
}

bool PlacesStore::is_bookmarked(const String& address) const {
    return places_.bookmark_index(to_std(address)) >= 0;
}

Array PlacesStore::bookmarks() const {
    Array out;
    for (const auto& b : places_.bookmarks()) {
        Dictionary d;
        d["address"] = to_godot(b.address);
        d["title"] = to_godot(b.title);
        d["added"] = b.added;
        const auto* h = places_.find_history(b.address);
        d["thumbnail"] = h ? to_godot(h->thumbnail) : String();
        out.push_back(d);
    }
    return out;
}

Array PlacesStore::suggest(const String& query, int64_t limit) const {
    Array out;
    for (const auto& s : places_.suggest(to_std(query), static_cast<size_t>(std::max<int64_t>(0, limit)))) {
        Dictionary d;
        d["address"] = to_godot(s.address);
        d["title"] = to_godot(s.title);
        d["bookmark"] = s.bookmark;
        out.push_back(d);
    }
    return out;
}

PackedStringArray PlacesStore::take_orphan_thumbnails() {
    PackedStringArray out;
    for (const auto& t : places_.take_orphan_thumbnails()) out.push_back(to_godot(t));
    return out;
}

String PlacesStore::history_key(const String& address) {
    return to_godot(core::Places::history_key(to_std(address)));
}

}  // namespace webspace
