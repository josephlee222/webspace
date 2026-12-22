#pragma once
// Places: the spaces a person has visited (history) and saved (bookmarks),
// Pure data plus a JSON form; where the JSON is kept is behind PlacesStorage,
// so a synced store can replace the local file later without touching the rest
// (bookmark sync is still undecided).
//
// History has one entry per address without its #spawn fragment, most
// recent first, capped at 500. Bookmarks keep the full address (with
// #spawn) in the order the person arranged them.

#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

namespace webspace::core {

struct HistoryEntry {
    std::string address;  // without #fragment
    std::string title;
    std::string thumbnail;   // a path the app owns (user://places/thumbs/...)
    int64_t last_visit = 0;  // unix seconds
    int64_t visits = 0;
};

struct Bookmark {
    std::string address;  // with #spawn when it has one
    std::string title;
    int64_t added = 0;
};

struct Suggestion {
    std::string address;
    std::string title;
    bool bookmark = false;
};

// Where the places JSON lives.
class PlacesStorage {
public:
    virtual ~PlacesStorage() = default;
    // The stored text, or nullopt when nothing is stored yet.
    virtual std::optional<std::string> read() = 0;
    // Replaces the stored text; a reader never sees half a write.
    virtual bool write(std::string_view text) = 0;
    // Keeps an unreadable copy aside (file.bak) before it is replaced.
    virtual void keep_backup() = 0;
};

// One JSON file per device. Writes go to file.tmp and are renamed over the
// file, so a crash leaves the old or the new file, never a mix.
class FilePlacesStorage final : public PlacesStorage {
public:
    explicit FilePlacesStorage(std::filesystem::path file) : file_(std::move(file)) {}
    std::optional<std::string> read() override;
    bool write(std::string_view text) override;
    void keep_backup() override;
    const std::filesystem::path& file() const { return file_; }

private:
    std::filesystem::path file_;
};

class Places {
public:
    static constexpr int kVersion = 1;
    static constexpr size_t kHistoryCap = 500;
    static constexpr size_t kTitleMax = 200;
    static constexpr size_t kAddressMax = 2048;

    enum class Loaded {
        Fresh,  // nothing stored yet
        Ok,
        Corrupt,  // unreadable: a .bak was kept and places start empty
        TooNew,   // written by a newer app: kept as it is, not saved over
    };

    Loaded load(PlacesStorage& storage);
    std::string to_json() const;
    // False (and nothing changed) if `text` is not a places document.
    bool from_json(std::string_view text, bool* too_new = nullptr);

    // A newer app's file must not be overwritten by this one.
    bool can_save() const { return !read_only_; }
    // Bumps on every change, so a caller can tell when to save or redraw.
    uint64_t revision() const { return revision_; }

    // History key: the address without its #fragment.
    static std::string history_key(std::string_view address);

    // Records a visit. An empty title or thumbnail keeps the old one.
    void visit(std::string_view address, std::string_view title, std::string_view thumbnail, int64_t now);
    bool remove_history(std::string_view address);
    void clear_history();
    const std::vector<HistoryEntry>& history() const { return history_; }
    const HistoryEntry* find_history(std::string_view address) const;
    // Entries whose title or address contains every word of `query`
    // (case-insensitive), most recent first.
    std::vector<const HistoryEntry*> search_history(std::string_view query, size_t limit) const;

    bool add_bookmark(std::string_view address, std::string_view title, int64_t now);
    bool remove_bookmark(std::string_view address);
    bool rename_bookmark(std::string_view address, std::string_view title);
    bool move_bookmark(size_t from, size_t to);
    // Index of the bookmark for exactly this address, or -1.
    int bookmark_index(std::string_view address) const;
    const std::vector<Bookmark>& bookmarks() const { return bookmarks_; }

    // Address bar suggestions: matching bookmarks first, then history by
    // visits and recency; one row per address.
    std::vector<Suggestion> suggest(std::string_view query, size_t limit) const;

    // Thumbnails of history entries that were removed since the last call,
    // for the app to delete.
    std::vector<std::string> take_orphan_thumbnails();

private:
    void changed() { ++revision_; }
    void trim();

    std::vector<HistoryEntry> history_;  // most recent first
    std::vector<Bookmark> bookmarks_;
    std::vector<std::string> orphans_;
    uint64_t revision_ = 0;
    bool read_only_ = false;
};

// Writes places JSON on its own thread so the caller never waits on disk.
// submit() replaces any write still pending (only the newest matters);
// flush() blocks until everything submitted is on disk.
class PlacesSaver {
public:
    // Without a thread, submit() writes at once.
    explicit PlacesSaver(std::shared_ptr<PlacesStorage> storage, bool threaded = true);
    ~PlacesSaver();  // finishes the pending write
    PlacesSaver(const PlacesSaver&) = delete;
    PlacesSaver& operator=(const PlacesSaver&) = delete;

    void submit(std::string text);
    bool flush();
    uint64_t writes() const;

private:
    void run();

    std::shared_ptr<PlacesStorage> storage_;
    mutable std::mutex mu_;
    std::condition_variable cv_;
    std::condition_variable idle_cv_;
    std::optional<std::string> pending_;
    bool busy_ = false;
    bool stop_ = false;
    bool ok_ = true;
    uint64_t writes_ = 0;
    std::thread thread_;
};

}  // namespace webspace::core
