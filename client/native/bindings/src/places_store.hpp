#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <memory>

#include "webspace/core/places.hpp"

namespace webspace {

// History and bookmarks for GDScript, over core::Places. Every change is saved
// on a worker thread (core::PlacesSaver; on the main thread in a browser), at
// most once per frame however many changes the frame made. Emits `changed`
// after each change so lists can redraw.
class PlacesStore : public godot::RefCounted {
    GDCLASS(PlacesStore, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    PlacesStore() = default;
    ~PlacesStore() override;

    // Opens the places file at an OS path (ProjectSettings.globalize_path).
    // Returns "fresh", "ok", "corrupt" (a .bak was kept) or "too_new".
    godot::String open(const godot::String& path);
    bool flush();
    bool can_save() const { return places_.can_save(); }

    void visit(const godot::String& address, const godot::String& title, const godot::String& thumbnail);
    bool remove_history(const godot::String& address);
    void clear_history();
    godot::Array history(int64_t limit) const;
    godot::Array search_history(const godot::String& query, int64_t limit) const;
    godot::Dictionary find_history(const godot::String& address) const;
    int64_t history_size() const { return static_cast<int64_t>(places_.history().size()); }

    bool add_bookmark(const godot::String& address, const godot::String& title);
    bool remove_bookmark(const godot::String& address);
    bool rename_bookmark(const godot::String& address, const godot::String& title);
    bool move_bookmark(int64_t from, int64_t to);
    bool is_bookmarked(const godot::String& address) const;
    godot::Array bookmarks() const;

    godot::Array suggest(const godot::String& query, int64_t limit) const;
    godot::PackedStringArray take_orphan_thumbnails();
    static godot::String history_key(const godot::String& address);

    void _save_now();

private:
    void changed();

    core::Places places_;
    std::shared_ptr<core::PlacesStorage> storage_;
    std::unique_ptr<core::PlacesSaver> saver_;
    bool save_queued_ = false;
};

}  // namespace webspace
