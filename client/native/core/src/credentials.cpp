#include "webspace/core/credentials.hpp"

#include <map>
#include <mutex>
#include <utility>

namespace webspace::core::credentials {

namespace {

std::mutex& mu() {
    static std::mutex m;
    return m;
}

// (origin, path without a trailing "/") -> Authorization value.
std::map<std::pair<std::string, std::string>, std::string>& table() {
    static std::map<std::pair<std::string, std::string>, std::string> t;
    return t;
}

std::string trimmed(const std::string& path) {
    std::string p = path.empty() || path[0] != '/' ? "/" + path : path;
    while (p.size() > 1 && p.back() == '/') p.pop_back();
    return p;
}

bool covers(const std::string& base, const std::string& path) {
    if (base == "/") return true;
    return path == base ||
           (path.size() > base.size() && path.compare(0, base.size(), base) == 0 && path[base.size()] == '/');
}

}  // namespace

void set(const std::string& origin, const std::string& path, const std::string& authorization) {
    std::lock_guard lock(mu());
    table()[{origin, trimmed(path)}] = authorization;
}

void clear(const std::string& origin, const std::string& path) {
    std::lock_guard lock(mu());
    auto& t = table();
    if (!path.empty()) {
        t.erase({origin, trimmed(path)});
        return;
    }
    for (auto it = t.begin(); it != t.end();) {
        it = it->first.first == origin ? t.erase(it) : std::next(it);
    }
}

void clear_all() {
    std::lock_guard lock(mu());
    table().clear();
}

std::string for_url(const Url& url) {
    std::lock_guard lock(mu());
    const auto& t = table();
    if (t.empty()) return {};
    const std::string origin = url.origin();
    std::string best;
    size_t best_len = 0;
    for (const auto& [k, v] : t) {
        if (k.first == origin && covers(k.second, url.path()) && (best.empty() || k.second.size() > best_len)) {
            best = v;
            best_len = k.second.size();
        }
    }
    return best;
}

}  // namespace webspace::core::credentials
