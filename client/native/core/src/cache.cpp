#include "webspace/core/cache.hpp"

#include <algorithm>
#include <array>
#include <chrono>
#include <utility>
#include <vector>

namespace fs = std::filesystem;

namespace webspace::core {

namespace {

constexpr auto kStalePartial = std::chrono::hours(24 * 7);
constexpr size_t kIoChunk = 1 << 16;

std::string lower(std::string_view s) {
    std::string out(s);
    for (auto& c : out) {
        if (c >= 'A' && c <= 'F') c = static_cast<char>(c - 'A' + 'a');
    }
    return out;
}

bool is_lower_hex(std::string_view s) {
    return Sha256::is_hex_digest(s) && std::none_of(s.begin(), s.end(), [](char c) { return c >= 'A' && c <= 'F'; });
}

// Hashes a whole file. Returns false on read error.
bool hash_file(const fs::path& p, Sha256& h, uint64_t& bytes) {
    std::ifstream in(p, std::ios::binary);
    if (!in) return false;
    std::array<char, kIoChunk> buf;
    bytes = 0;
    while (in) {
        in.read(buf.data(), buf.size());
        const auto n = static_cast<size_t>(in.gcount());
        if (n == 0) break;
        h.update(std::string_view(buf.data(), n));
        bytes += n;
    }
    return in.eof();
}

}  // namespace

// ---------------------------------------------------------------------------
// Writer
// ---------------------------------------------------------------------------

AssetCache::Writer::Writer(Writer&& o) noexcept {
    *this = std::move(o);
}

AssetCache::Writer& AssetCache::Writer::operator=(Writer&& o) noexcept {
    if (this != &o) {
        close_and_keep();
        cache_ = std::exchange(o.cache_, nullptr);
        path_ = std::move(o.path_);
        expected_ = std::move(o.expected_);
        out_ = std::move(o.out_);
        hash_ = o.hash_;
        size_ = o.size_;
        resumed_ = o.resumed_;
        done_ = std::exchange(o.done_, true);
        failed_ = o.failed_;
    }
    return *this;
}

AssetCache::Writer::~Writer() {
    close_and_keep();
}

void AssetCache::Writer::close_and_keep() {
    if (!cache_ || done_) return;
    out_.close();
    std::error_code ec;
    // A known hash can be resumed later; a temp file cannot, so drop it.
    if (expected_.empty() || failed_) fs::remove(path_, ec);
    done_ = true;
}

bool AssetCache::Writer::write(std::span<const uint8_t> data) {
    if (done_ || failed_) return false;
    out_.write(reinterpret_cast<const char*>(data.data()), static_cast<std::streamsize>(data.size()));
    if (!out_) {
        failed_ = true;
        return false;
    }
    hash_.update(data);
    size_ += data.size();
    return true;
}

bool AssetCache::Writer::restart() {
    if (done_) return false;
    out_.close();
    out_.open(path_, std::ios::binary | std::ios::trunc);
    hash_.reset();
    size_ = 0;
    resumed_ = 0;
    failed_ = !out_;
    return !failed_;
}

std::optional<std::string> AssetCache::Writer::commit() {
    if (done_) return std::nullopt;
    out_.flush();
    const bool io_ok = !failed_ && static_cast<bool>(out_);
    out_.close();
    done_ = true;
    std::error_code ec;
    const std::string hex = Sha256::hex(hash_.finish());
    if (!io_ok || (!expected_.empty() && hex != expected_)) {
        fs::remove(path_, ec);
        return std::nullopt;
    }
    if (!cache_->adopt(path_, hex, size_)) {
        fs::remove(path_, ec);
        return std::nullopt;
    }
    return hex;
}

// ---------------------------------------------------------------------------
// AssetCache
// ---------------------------------------------------------------------------

AssetCache::AssetCache(fs::path dir, uint64_t cap) : dir_(std::move(dir)), cap_(cap) {}

std::unique_ptr<AssetCache> AssetCache::open(const fs::path& dir, uint64_t cap_bytes) {
    std::error_code ec;
    for (const char* sub : {"objects", "partial", "urls"}) {
        fs::create_directories(dir / sub, ec);
        if (ec) return nullptr;
    }
    std::unique_ptr<AssetCache> c(new AssetCache(dir, cap_bytes));
    c->scan();
    std::lock_guard lock(c->mu_);
    c->trim_locked(c->cap_);
    return c;
}

void AssetCache::scan() {
    std::error_code ec;
    struct Found {
        std::string hex;
        uint64_t bytes;
        fs::file_time_type mtime;
    };
    std::vector<Found> found;

    for (fs::recursive_directory_iterator it(dir_ / "objects", ec), end; !ec && it != end; it.increment(ec)) {
        const fs::path p = it->path();
        if (it->is_directory(ec)) {
            if (it.depth() > 0) it.disable_recursion_pending();
            continue;
        }
        std::string name = p.filename().string();
        const std::string parent = p.parent_path().filename().string();
        const uint64_t size = it->file_size(ec);
        // Only <2 hex>/<64 hex> files with content belong here.
        if (ec || !is_lower_hex(name) || parent != name.substr(0, 2) || size == 0 || it.depth() != 1) {
            std::error_code rm;
            fs::remove(p, rm);
            ec.clear();
            continue;
        }
        found.push_back({std::move(name), size, it->last_write_time(ec)});
        ec.clear();
    }

    const auto now = fs::file_time_type::clock::now();
    for (fs::directory_iterator it(dir_ / "partial", ec), end; !ec && it != end; it.increment(ec)) {
        const std::string name = it->path().filename().string();
        const bool part = name.size() == 69 && name.ends_with(".part") && is_lower_hex(name.substr(0, 64));
        std::error_code e2;
        const bool stale = now - it->last_write_time(e2) > kStalePartial;
        if (!part || stale || e2) fs::remove_all(it->path(), e2);
    }

    // Seed LRU order from modification times (get() touches them).
    std::sort(found.begin(), found.end(), [](const Found& a, const Found& b) { return a.mtime < b.mtime; });
    std::lock_guard lock(mu_);
    for (auto& f : found) {
        entries_[f.hex] = Entry{f.bytes, ++tick_, 0};
        total_ += f.bytes;
    }
}

fs::path AssetCache::object_path(std::string_view hex) const {
    return dir_ / "objects" / std::string(hex.substr(0, 2)) / std::string(hex);
}

fs::path AssetCache::part_path(std::string_view hex) const {
    return dir_ / "partial" / (std::string(hex) + ".part");
}

fs::path AssetCache::alias_path(std::string_view url) const {
    return dir_ / "urls" / Sha256::hex(Sha256::of({reinterpret_cast<const uint8_t*>(url.data()), url.size()}));
}

std::optional<AssetCache::Writer> AssetCache::writer(std::string_view expected_hex) {
    if (!expected_hex.empty() && !Sha256::is_hex_digest(expected_hex)) return std::nullopt;
    Writer w;
    w.cache_ = this;
    w.expected_ = lower(expected_hex);
    std::error_code ec;
    if (w.expected_.empty()) {
        std::lock_guard lock(mu_);
        w.path_ = dir_ / "partial" / ("tmp-" + std::to_string(++tmp_counter_));
        fs::remove(w.path_, ec);  // leftover from an earlier run
    } else {
        w.path_ = part_path(w.expected_);
        // Resume: re-hash what is already there, then append.
        uint64_t have = 0;
        if (fs::exists(w.path_, ec) && !hash_file(w.path_, w.hash_, have)) {
            w.hash_.reset();
            have = 0;
            fs::remove(w.path_, ec);
        }
        w.size_ = w.resumed_ = have;
    }
    w.out_.open(w.path_, std::ios::binary | std::ios::app);
    if (!w.out_) {
        w.done_ = true;
        return std::nullopt;
    }
    return w;
}

std::optional<std::string> AssetCache::put(std::span<const uint8_t> data, std::string_view expected_hex) {
    auto w = writer(expected_hex);
    if (!w) return std::nullopt;
    // Whole-buffer puts never resume: start clean.
    if (w->resumed_from() > 0 && !w->restart()) return std::nullopt;
    if (!w->write(data)) return std::nullopt;
    return w->commit();
}

bool AssetCache::adopt(const fs::path& from, const std::string& hex, uint64_t bytes) {
    const fs::path to = object_path(hex);
    std::error_code ec;
    fs::create_directories(to.parent_path(), ec);
    std::lock_guard lock(mu_);
    auto it = entries_.find(hex);
    if (it != entries_.end()) {
        // Same content is already here; keep the existing file.
        fs::remove(from, ec);
        it->second.last_use = ++tick_;
        return true;
    }
    fs::rename(from, to, ec);  // atomic on one volume; replaces on every OS
    if (ec) return false;
    entries_[hex] = Entry{bytes, ++tick_, 0};
    total_ += bytes;
    trim_locked(cap_);
    return true;
}

bool AssetCache::contains(std::string_view hex) const {
    std::lock_guard lock(mu_);
    return entries_.contains(lower(hex));
}

std::optional<fs::path> AssetCache::get(std::string_view hex_in) {
    const std::string hex = lower(hex_in);
    std::lock_guard lock(mu_);
    auto it = entries_.find(hex);
    if (it == entries_.end()) return std::nullopt;
    const fs::path p = object_path(hex);
    std::error_code ec;
    const uint64_t size = fs::file_size(p, ec);
    if (ec || size != it->second.bytes) {
        erase_locked(hex);
        return std::nullopt;
    }
    it->second.last_use = ++tick_;
    // Persist recency for the next run's scan; failure only costs LRU order.
    fs::last_write_time(p, fs::file_time_type::clock::now(), ec);
    return p;
}

bool AssetCache::verify(std::string_view hex_in) {
    const std::string hex = lower(hex_in);
    fs::path p;
    {
        std::lock_guard lock(mu_);
        if (!entries_.contains(hex)) return false;
        p = object_path(hex);
    }
    Sha256 h;
    uint64_t bytes = 0;  // hashed outside the lock: files can be large
    const bool ok = hash_file(p, h, bytes) && Sha256::hex(h.finish()) == hex;
    if (!ok) {
        std::lock_guard lock(mu_);
        erase_locked(hex);
    }
    return ok;
}

bool AssetCache::remove(std::string_view hex) {
    std::lock_guard lock(mu_);
    const std::string h = lower(hex);
    if (!entries_.contains(h)) return false;
    erase_locked(h);
    return true;
}

void AssetCache::erase_locked(const std::string& hex) {
    auto it = entries_.find(hex);
    if (it == entries_.end()) return;
    total_ -= it->second.bytes;
    entries_.erase(it);
    std::error_code ec;
    fs::remove(object_path(hex), ec);
}

void AssetCache::pin(std::string_view hex) {
    std::lock_guard lock(mu_);
    if (auto it = entries_.find(lower(hex)); it != entries_.end()) ++it->second.pins;
}

void AssetCache::unpin(std::string_view hex) {
    std::lock_guard lock(mu_);
    if (auto it = entries_.find(lower(hex)); it != entries_.end() && it->second.pins > 0) --it->second.pins;
}

void AssetCache::trim(uint64_t cap) {
    std::lock_guard lock(mu_);
    trim_locked(cap);
}

void AssetCache::trim_locked(uint64_t cap) {
    if (total_ <= cap) return;
    std::vector<std::pair<uint64_t, std::string>> order;
    order.reserve(entries_.size());
    for (const auto& [hex, e] : entries_) {
        if (e.pins == 0) order.emplace_back(e.last_use, hex);
    }
    std::sort(order.begin(), order.end());
    for (const auto& [use, hex] : order) {
        if (total_ <= cap) break;
        erase_locked(hex);
    }
}

void AssetCache::set_alias(std::string_view url, const Alias& a) {
    if (!is_lower_hex(a.hash) || a.etag.find('\n') != std::string::npos) return;
    const fs::path p = alias_path(url);
    const fs::path tmp = fs::path(p).concat(".tmp");
    {
        std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
        out << a.hash << '\n' << a.etag << '\n';
        if (!out) return;
    }
    std::error_code ec;
    fs::rename(tmp, p, ec);
}

std::optional<AssetCache::Alias> AssetCache::alias(std::string_view url) const {
    std::ifstream in(alias_path(url), std::ios::binary);
    Alias a;
    if (!std::getline(in, a.hash) || !is_lower_hex(a.hash)) return std::nullopt;
    std::getline(in, a.etag);
    if (!contains(a.hash)) return std::nullopt;  // the object was evicted
    return a;
}

uint64_t AssetCache::total_bytes() const {
    std::lock_guard lock(mu_);
    return total_;
}

size_t AssetCache::object_count() const {
    std::lock_guard lock(mu_);
    return entries_.size();
}

uint64_t AssetCache::partial_bytes(std::string_view hex) const {
    if (!Sha256::is_hex_digest(hex)) return 0;
    std::error_code ec;
    const uint64_t n = fs::file_size(part_path(lower(hex)), ec);
    return ec ? 0 : n;
}

}  // namespace webspace::core
