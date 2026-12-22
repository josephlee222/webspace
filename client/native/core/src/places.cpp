#include "webspace/core/places.hpp"

#include <yyjson.h>

#include <algorithm>
#include <cctype>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <system_error>
#include <unordered_set>

namespace webspace::core {

namespace {

std::string clip(std::string_view s, size_t max) {
    return std::string(s.substr(0, max));
}

std::string lower(std::string_view s) {
    std::string out(s);
    std::transform(out.begin(), out.end(), out.begin(), [](unsigned char c) { return std::tolower(c); });
    return out;
}

std::vector<std::string> words(std::string_view query) {
    std::vector<std::string> out;
    std::string q = lower(query);
    std::istringstream in(q);
    for (std::string w; in >> w;) out.push_back(w);
    return out;
}

bool matches(const std::vector<std::string>& ws, std::string_view title, std::string_view address) {
    if (ws.empty()) return true;
    std::string t = lower(title);
    std::string a = lower(address);
    for (const auto& w : ws) {
        if (t.find(w) == std::string::npos && a.find(w) == std::string::npos) return false;
    }
    return true;
}

std::string str(yyjson_val* obj, const char* key, size_t max) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    return yyjson_is_str(v) ? clip({yyjson_get_str(v), yyjson_get_len(v)}, max) : std::string();
}

int64_t num(yyjson_val* obj, const char* key) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    return yyjson_is_int(v) ? yyjson_get_sint(v) : 0;
}

struct DocFree {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
};
struct MutDocFree {
    void operator()(yyjson_mut_doc* d) const { yyjson_mut_doc_free(d); }
};

}  // namespace

// ---- FilePlacesStorage -------------------------------------------------

std::optional<std::string> FilePlacesStorage::read() {
    std::ifstream in(file_, std::ios::binary | std::ios::ate);
    if (!in) return std::nullopt;
    std::string text(static_cast<size_t>(in.tellg()), '\0');
    in.seekg(0);
    in.read(text.data(), static_cast<std::streamsize>(text.size()));
    return in ? std::optional(std::move(text)) : std::nullopt;
}

bool FilePlacesStorage::write(std::string_view text) {
    std::error_code ec;
    std::filesystem::create_directories(file_.parent_path(), ec);
    auto tmp = file_;
    tmp += ".tmp";
    {
        std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
        if (!out) return false;
        out.write(text.data(), static_cast<std::streamsize>(text.size()));
        out.flush();
        if (!out) return false;
    }
    // rename() replaces the target atomically on POSIX and, through
    // MoveFileEx(REPLACE_EXISTING), on Windows.
    std::filesystem::rename(tmp, file_, ec);
    if (ec) {
        std::filesystem::remove(tmp, ec);
        return false;
    }
    return true;
}

void FilePlacesStorage::keep_backup() {
    std::error_code ec;
    auto bak = file_;
    bak += ".bak";
    std::filesystem::copy_file(file_, bak, std::filesystem::copy_options::overwrite_existing, ec);
}

// ---- Places ------------------------------------------------------------

Places::Loaded Places::load(PlacesStorage& storage) {
    history_.clear();
    bookmarks_.clear();
    read_only_ = false;
    changed();
    auto text = storage.read();
    if (!text) return Loaded::Fresh;
    bool too_new = false;
    if (from_json(*text, &too_new)) return Loaded::Ok;
    if (too_new) {
        read_only_ = true;
        return Loaded::TooNew;
    }
    storage.keep_backup();
    return Loaded::Corrupt;
}

bool Places::from_json(std::string_view text, bool* too_new) {
    std::unique_ptr<yyjson_doc, DocFree> doc(yyjson_read(text.data(), text.size(), 0));
    if (!doc) return false;
    yyjson_val* root = yyjson_doc_get_root(doc.get());
    if (!yyjson_is_obj(root)) return false;
    yyjson_val* version = yyjson_obj_get(root, "version");
    if (!yyjson_is_int(version)) return false;
    if (yyjson_get_sint(version) > kVersion) {
        if (too_new) *too_new = true;
        return false;
    }
    std::vector<HistoryEntry> history;
    std::vector<Bookmark> bookmarks;
    yyjson_val* h = yyjson_obj_get(root, "history");
    if (h && !yyjson_is_arr(h)) return false;
    size_t i, n;
    yyjson_val* item;
    yyjson_arr_foreach(h, i, n, item) {
        if (!yyjson_is_obj(item)) continue;
        HistoryEntry e;
        e.address = history_key(str(item, "address", kAddressMax));
        if (e.address.empty()) continue;
        e.title = str(item, "title", kTitleMax);
        e.thumbnail = str(item, "thumbnail", kAddressMax);
        e.last_visit = num(item, "last_visit");
        e.visits = std::max<int64_t>(1, num(item, "visits"));
        history.push_back(std::move(e));
    }
    yyjson_val* b = yyjson_obj_get(root, "bookmarks");
    if (b && !yyjson_is_arr(b)) return false;
    yyjson_arr_foreach(b, i, n, item) {
        if (!yyjson_is_obj(item)) continue;
        Bookmark bm;
        bm.address = str(item, "address", kAddressMax);
        if (bm.address.empty()) continue;
        bm.title = str(item, "title", kTitleMax);
        bm.added = num(item, "added");
        bookmarks.push_back(std::move(bm));
    }
    // Duplicates (a hand-edited file) keep the first, i.e. the most recent.
    std::stable_sort(history.begin(), history.end(),
                     [](const HistoryEntry& x, const HistoryEntry& y) { return x.last_visit > y.last_visit; });
    std::unordered_set<std::string> seen;
    seen.reserve(history.size());
    std::erase_if(history, [&](const HistoryEntry& e) { return !seen.insert(e.address).second; });
    history_ = std::move(history);
    bookmarks_ = std::move(bookmarks);
    trim();
    orphans_.clear();
    changed();
    return true;
}

std::string Places::to_json() const {
    std::unique_ptr<yyjson_mut_doc, MutDocFree> doc(yyjson_mut_doc_new(nullptr));
    yyjson_mut_val* root = yyjson_mut_obj(doc.get());
    yyjson_mut_doc_set_root(doc.get(), root);
    yyjson_mut_obj_add_int(doc.get(), root, "version", kVersion);
    yyjson_mut_val* h = yyjson_mut_obj_add_arr(doc.get(), root, "history");
    for (const auto& e : history_) {
        yyjson_mut_val* o = yyjson_mut_arr_add_obj(doc.get(), h);
        yyjson_mut_obj_add_strncpy(doc.get(), o, "address", e.address.data(), e.address.size());
        yyjson_mut_obj_add_strncpy(doc.get(), o, "title", e.title.data(), e.title.size());
        if (!e.thumbnail.empty())
            yyjson_mut_obj_add_strncpy(doc.get(), o, "thumbnail", e.thumbnail.data(), e.thumbnail.size());
        yyjson_mut_obj_add_int(doc.get(), o, "last_visit", e.last_visit);
        yyjson_mut_obj_add_int(doc.get(), o, "visits", e.visits);
    }
    yyjson_mut_val* b = yyjson_mut_obj_add_arr(doc.get(), root, "bookmarks");
    for (const auto& bm : bookmarks_) {
        yyjson_mut_val* o = yyjson_mut_arr_add_obj(doc.get(), b);
        yyjson_mut_obj_add_strncpy(doc.get(), o, "address", bm.address.data(), bm.address.size());
        yyjson_mut_obj_add_strncpy(doc.get(), o, "title", bm.title.data(), bm.title.size());
        yyjson_mut_obj_add_int(doc.get(), o, "added", bm.added);
    }
    size_t len = 0;
    char* json = yyjson_mut_write(doc.get(), 0, &len);
    if (!json) return {};
    std::string out(json, len);
    free(json);
    return out;
}

std::string Places::history_key(std::string_view address) {
    auto hash = address.find('#');
    return clip(address.substr(0, hash), kAddressMax);
}

void Places::visit(std::string_view address, std::string_view title, std::string_view thumbnail, int64_t now) {
    std::string key = history_key(address);
    if (key.empty()) return;
    auto it = std::find_if(history_.begin(), history_.end(), [&](const HistoryEntry& e) { return e.address == key; });
    HistoryEntry e;
    if (it != history_.end()) {
        e = std::move(*it);
        history_.erase(it);
    } else {
        e.address = key;
    }
    if (!title.empty()) e.title = clip(title, kTitleMax);
    if (!thumbnail.empty() && thumbnail != e.thumbnail) {
        if (!e.thumbnail.empty()) orphans_.push_back(e.thumbnail);
        e.thumbnail = clip(thumbnail, kAddressMax);
    }
    e.last_visit = now;
    e.visits += 1;
    history_.insert(history_.begin(), std::move(e));
    trim();
    changed();
}

void Places::trim() {
    while (history_.size() > kHistoryCap) {
        if (!history_.back().thumbnail.empty()) orphans_.push_back(history_.back().thumbnail);
        history_.pop_back();
    }
}

bool Places::remove_history(std::string_view address) {
    std::string key = history_key(address);
    auto it = std::find_if(history_.begin(), history_.end(), [&](const HistoryEntry& e) { return e.address == key; });
    if (it == history_.end()) return false;
    if (!it->thumbnail.empty()) orphans_.push_back(it->thumbnail);
    history_.erase(it);
    changed();
    return true;
}

void Places::clear_history() {
    for (const auto& e : history_) {
        if (!e.thumbnail.empty()) orphans_.push_back(e.thumbnail);
    }
    history_.clear();
    changed();
}

const HistoryEntry* Places::find_history(std::string_view address) const {
    std::string key = history_key(address);
    for (const auto& e : history_) {
        if (e.address == key) return &e;
    }
    return nullptr;
}

std::vector<const HistoryEntry*> Places::search_history(std::string_view query, size_t limit) const {
    auto ws = words(query);
    std::vector<const HistoryEntry*> out;
    for (const auto& e : history_) {
        if (out.size() >= limit) break;
        if (matches(ws, e.title, e.address)) out.push_back(&e);
    }
    return out;
}

bool Places::add_bookmark(std::string_view address, std::string_view title, int64_t now) {
    if (address.empty() || bookmark_index(address) >= 0) return false;
    bookmarks_.push_back({clip(address, kAddressMax), clip(title, kTitleMax), now});
    changed();
    return true;
}

bool Places::remove_bookmark(std::string_view address) {
    int i = bookmark_index(address);
    if (i < 0) return false;
    bookmarks_.erase(bookmarks_.begin() + i);
    changed();
    return true;
}

bool Places::rename_bookmark(std::string_view address, std::string_view title) {
    int i = bookmark_index(address);
    if (i < 0) return false;
    bookmarks_[static_cast<size_t>(i)].title = clip(title, kTitleMax);
    changed();
    return true;
}

bool Places::move_bookmark(size_t from, size_t to) {
    if (from >= bookmarks_.size() || to >= bookmarks_.size()) return false;
    if (from == to) return true;
    Bookmark b = std::move(bookmarks_[from]);
    bookmarks_.erase(bookmarks_.begin() + static_cast<std::ptrdiff_t>(from));
    bookmarks_.insert(bookmarks_.begin() + static_cast<std::ptrdiff_t>(to), std::move(b));
    changed();
    return true;
}

int Places::bookmark_index(std::string_view address) const {
    for (size_t i = 0; i < bookmarks_.size(); ++i) {
        if (bookmarks_[i].address == address) return static_cast<int>(i);
    }
    return -1;
}

std::vector<Suggestion> Places::suggest(std::string_view query, size_t limit) const {
    auto ws = words(query);
    std::vector<Suggestion> out;
    auto listed = [&](std::string_view address) {
        std::string key = history_key(address);
        return std::any_of(out.begin(), out.end(), [&](const Suggestion& s) { return history_key(s.address) == key; });
    };
    for (const auto& b : bookmarks_) {
        if (out.size() >= limit) return out;
        if (matches(ws, b.title, b.address) && !listed(b.address)) out.push_back({b.address, b.title, true});
    }
    std::vector<const HistoryEntry*> hits;
    for (const auto& e : history_) {
        if (matches(ws, e.title, e.address)) hits.push_back(&e);
    }
    // Often-visited places first; among equals, the most recent (the
    // history order, which stable_sort keeps).
    std::stable_sort(hits.begin(), hits.end(), [](const HistoryEntry* x, const HistoryEntry* y) {
        return std::min<int64_t>(x->visits, 10) > std::min<int64_t>(y->visits, 10);
    });
    for (const auto* e : hits) {
        if (out.size() >= limit) break;
        if (!listed(e->address)) out.push_back({e->address, e->title, false});
    }
    return out;
}

std::vector<std::string> Places::take_orphan_thumbnails() {
    std::vector<std::string> out;
    out.swap(orphans_);
    // A thumbnail still used by another entry stays.
    std::erase_if(out, [&](const std::string& t) {
        return std::any_of(history_.begin(), history_.end(), [&](const HistoryEntry& e) { return e.thumbnail == t; });
    });
    return out;
}

// ---- PlacesSaver -------------------------------------------------------

PlacesSaver::PlacesSaver(std::shared_ptr<PlacesStorage> storage, bool threaded) : storage_(std::move(storage)) {
    if (threaded) thread_ = std::thread([this] { run(); });
}

PlacesSaver::~PlacesSaver() {
    {
        std::lock_guard lock(mu_);
        stop_ = true;
    }
    cv_.notify_all();
    if (thread_.joinable()) thread_.join();
}

void PlacesSaver::submit(std::string text) {
    if (!thread_.joinable()) {
        ok_ = storage_->write(text);
        ++writes_;
        return;
    }
    {
        std::lock_guard lock(mu_);
        pending_ = std::move(text);
    }
    cv_.notify_all();
}

bool PlacesSaver::flush() {
    std::unique_lock lock(mu_);
    idle_cv_.wait(lock, [&] { return !pending_ && !busy_; });
    return ok_;
}

uint64_t PlacesSaver::writes() const {
    std::lock_guard lock(mu_);
    return writes_;
}

void PlacesSaver::run() {
    std::unique_lock lock(mu_);
    for (;;) {
        cv_.wait(lock, [&] { return stop_ || pending_; });
        if (!pending_) return;  // stopping with nothing left to write
        std::string text = std::move(*pending_);
        pending_.reset();
        busy_ = true;
        lock.unlock();
        bool ok = storage_->write(text);
        lock.lock();
        busy_ = false;
        ok_ = ok;
        ++writes_;
        idle_cv_.notify_all();
    }
}

}  // namespace webspace::core
