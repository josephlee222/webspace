#include "webspace/core/navigator.hpp"
#include "webspace/proto/contract_generated.h"

#include <yyjson.h>

#include <algorithm>
#include <cctype>
#include <memory>

namespace webspace::core {

const char* to_string(NavError e) {
    switch (e) {
        case NavError::None:
            return "none";
        case NavError::BadAddress:
            return "bad address";
        case NavError::NotSecure:
            return "not secure";
        case NavError::NotFound:
            return "not found";
        case NavError::Network:
            return "network error";
        case NavError::HttpError:
            return "HTTP error";
        case NavError::TooLarge:
            return "too large";
        case NavError::UpdateNeeded:
            return "update needed";
        case NavError::InvalidManifest:
            return "invalid manifest";
        case NavError::TooManyRedirects:
            return "too many redirects";
        case NavError::OtherSite:
            return "on another server";
        case NavError::Cancelled:
            return "cancelled";
    }
    return "unknown";
}

namespace {

char lower(char c) {
    return static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
}

std::string to_lower(std::string_view s) {
    std::string out(s);
    std::transform(out.begin(), out.end(), out.begin(), lower);
    return out;
}

bool is_space(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f';
}

// "text/html; charset=utf-8" -> "text/html"
std::string media_type(std::string_view content_type) {
    const auto semi = content_type.find(';');
    std::string_view t = content_type.substr(0, semi);
    while (!t.empty() && is_space(t.back())) t.remove_suffix(1);
    while (!t.empty() && is_space(t.front())) t.remove_prefix(1);
    return to_lower(t);
}

struct Fetched {
    int status = 0;
    std::string content_type;
    std::string location;
    std::string content_location;
    std::string body;
    bool too_large = false;
    HttpResult result;
};

class BodySink : public HttpSink {
public:
    BodySink(Fetched& f, size_t cap, const std::atomic<bool>* cancel) : f_(f), cap_(cap), cancel_(cancel) {}
    bool on_head(const HttpResponseHead& h) override {
        f_.status = h.status;
        f_.content_type = std::string(header(h.headers, "content-type"));
        f_.location = std::string(header(h.headers, "location"));
        f_.content_location = std::string(header(h.headers, "content-location"));
        return !(cancel_ && cancel_->load()) && h.status == 200;  // other bodies are not needed
    }
    bool on_body(std::span<const uint8_t> d) override {
        if (cancel_ && cancel_->load()) return false;
        if (f_.body.size() + d.size() > cap_) {
            f_.too_large = true;
            return false;
        }
        f_.body.append(reinterpret_cast<const char*>(d.data()), d.size());
        return true;
    }

private:
    Fetched& f_;
    size_t cap_;
    const std::atomic<bool>* cancel_;
};

NavError url_error(UrlError e) {
    return e == UrlError::NotSecure ? NavError::NotSecure : NavError::BadAddress;
}

NavError manifest_error(ManifestError e) {
    switch (e) {
        case ManifestError::TooLarge:
            return NavError::TooLarge;
        case ManifestError::UpdateNeeded:
            return NavError::UpdateNeeded;
        default:
            return NavError::InvalidManifest;
    }
}

// Value of attribute `name` inside one tag's text (after the tag name).
std::optional<std::string> attribute(std::string_view tag, std::string_view name) {
    size_t i = 0;
    while (i < tag.size()) {
        while (i < tag.size() && (is_space(tag[i]) || tag[i] == '/')) ++i;
        const size_t ks = i;
        while (i < tag.size() && !is_space(tag[i]) && tag[i] != '=' && tag[i] != '/') ++i;
        const std::string key = to_lower(tag.substr(ks, i - ks));
        while (i < tag.size() && is_space(tag[i])) ++i;
        std::string value;
        if (i < tag.size() && tag[i] == '=') {
            ++i;
            while (i < tag.size() && is_space(tag[i])) ++i;
            if (i < tag.size() && (tag[i] == '"' || tag[i] == '\'')) {
                const char q = tag[i++];
                const size_t vs = i;
                while (i < tag.size() && tag[i] != q) ++i;
                value = std::string(tag.substr(vs, i - vs));
                if (i < tag.size()) ++i;
            } else {
                const size_t vs = i;
                while (i < tag.size() && !is_space(tag[i])) ++i;
                value = std::string(tag.substr(vs, i - vs));
            }
        }
        if (key.empty()) {
            ++i;
            continue;
        }
        if (key == name) return value;
    }
    return std::nullopt;
}

bool has_token(std::string_view list, std::string_view token) {
    size_t i = 0;
    while (i < list.size()) {
        while (i < list.size() && is_space(list[i])) ++i;
        const size_t s = i;
        while (i < list.size() && !is_space(list[i])) ++i;
        if (to_lower(list.substr(s, i - s)) == token) return true;
    }
    return false;
}

struct DocDeleter {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
};

std::string trim_slash(std::string_view p) {
    while (p.size() > 1 && p.back() == '/') p.remove_suffix(1);
    return std::string(p);
}

}  // namespace

std::optional<std::string> find_webspace_link(std::string_view html) {
    const std::string lc = to_lower(html);
    size_t pos = 0;
    while ((pos = lc.find("<link", pos)) != std::string::npos) {
        const size_t start = pos + 5;
        if (start < lc.size() && !is_space(lc[start]) && lc[start] != '/') {
            pos = start;
            continue;  // <linker> and friends
        }
        const size_t end = lc.find('>', start);
        if (end == std::string::npos) break;
        const std::string_view tag = std::string_view(html).substr(start, end - start);
        const auto rel = attribute(tag, "rel");
        if (rel && has_token(*rel, "webspace")) {
            if (auto href = attribute(tag, "href"); href && !href->empty()) return href;
        }
        pos = end;
    }
    return std::nullopt;
}

std::optional<std::string> find_in_index(std::string_view index_json, std::string_view path) {
    std::unique_ptr<yyjson_doc, DocDeleter> doc(yyjson_read(index_json.data(), index_json.size(), 0));
    if (!doc) return std::nullopt;
    yyjson_val* root = yyjson_doc_get_root(doc.get());
    yyjson_val* fmt = yyjson_obj_get(root, "format");
    if (!yyjson_is_str(fmt) || std::string_view(yyjson_get_str(fmt)) != "webspace-index/1") return std::nullopt;
    const std::string want = trim_slash(path);
    size_t i = 0, max = 0;
    yyjson_val* e = nullptr;
    yyjson_arr_foreach(yyjson_obj_get(root, "spaces"), i, max, e) {
        yyjson_val* p = yyjson_obj_get(e, "path");
        yyjson_val* m = yyjson_obj_get(e, "manifest");
        if (!yyjson_is_str(p) || !yyjson_is_str(m)) continue;
        if (trim_slash({yyjson_get_str(p), yyjson_get_len(p)}) == want) {
            return std::string(yyjson_get_str(m), yyjson_get_len(m));
        }
    }
    return std::nullopt;
}

Navigation Navigator::resolve(std::string_view input, const std::atomic<bool>* cancel) {
    Navigation nav;
    // Records the error; returns a copy so it can also end resolve().
    auto fail = [&](NavError e, std::string msg) -> Navigation {
        nav.error = e;
        nav.message = std::move(msg);
        return nav;
    };

    UrlError ue = UrlError::None;
    auto start = Url::from_input(input, &ue);
    if (!start) return fail(url_error(ue), to_string(ue));
    nav.requested = start;
    nav.fragment = start->fragment();

    // Fetches with redirects; each redirect is one hop of the budget.
    int hops = 0;
    auto get = [&](Url url, std::string_view accept, size_t cap, Url& final_url) -> std::optional<Fetched> {
        for (;;) {
            if (!site_.empty() && url.origin() != site_) {
                if (nav.address.empty()) {  // else a page here, whose link led there
                    nav.address = url.str();
                    if (!url.has_fragment() && start->has_fragment()) nav.address += "#" + start->fragment();
                }
                fail(NavError::OtherSite, "on " + url.origin());
                return std::nullopt;
            }
            Fetched f;
            HttpRequest req;
            req.url = url.without_fragment();
            req.headers.emplace_back("Accept", std::string(accept));
            req.cancel = cancel;
            BodySink sink(f, cap, cancel);
            f.result = http_.fetch(req, sink);
            if (cancel && cancel->load()) {
                fail(NavError::Cancelled, "cancelled");
                return std::nullopt;
            }
            if (f.status >= 300 && f.status < 400 && f.status != 304) {
                if (++hops > kMaxNavigationHops) {
                    fail(NavError::TooManyRedirects, "more than 5 redirects");
                    return std::nullopt;
                }
                UrlError e = UrlError::None;
                auto next = url.resolve(f.location, &e);
                if (f.location.empty() || !next) {
                    fail(url_error(e), "bad redirect: " + f.location);
                    return std::nullopt;
                }
                url = std::move(*next);
                continue;
            }
            if (f.result.outcome == HttpOutcome::Network || f.status == 0) {
                fail(NavError::Network, f.result.message.empty() ? "cannot reach the server" : f.result.message);
                return std::nullopt;
            }
            nav.http_status = f.status;
            final_url = url;
            return f;
        }
    };

    Url url = *start;
    bool tried_index = false;
    const std::string accept_manifest = std::string(kManifestMediaType) + ", text/html;q=0.8, */*;q=0.1";

    auto try_index = [&](const Url& origin_url) -> std::optional<Url> {
        if (tried_index) return std::nullopt;
        tried_index = true;
        auto idx_url = origin_url.resolve("/.well-known/webspace");
        Url final_url;
        auto f = get(*idx_url, "application/json", contract::kMaxManifestBytes, final_url);
        if (!f) return std::nullopt;
        if (f->status != 200) return std::nullopt;
        auto ref = find_in_index(f->body, origin_url.path());
        if (!ref) return std::nullopt;
        auto m = final_url.resolve(*ref);
        if (!m || m->origin() != origin_url.origin()) return std::nullopt;
        return m;
    };

    for (bool first = true;; first = false) {
        Url final_url;
        auto f = get(url, accept_manifest, kMaxPageBytes, final_url);
        if (!f) return nav;
        if (first) {
            // HTTP redirects move the address (as in a web browser); a
            // <link rel=webspace> hop later on does not.
            nav.address = final_url.without_fragment();
            if (start->has_fragment()) nav.address += "#" + start->fragment();
        }
        if (f->too_large && media_type(f->content_type) == kManifestMediaType) {
            return fail(NavError::TooLarge, "the manifest is over 256 KB");
        }

        std::optional<Url> next;
        if (f->status == 200) {
            const std::string type = media_type(f->content_type);
            const bool looks_json = type == kManifestMediaType || type == "application/json" ||
                                    (!f->body.empty() && f->body.find_first_not_of(" \t\r\n") != std::string::npos &&
                                     f->body[f->body.find_first_not_of(" \t\r\n")] == '{');
            if (looks_json) {
                // Content-Location (same origin) is the manifest's own URL.
                Url base = final_url;
                if (!f->content_location.empty()) {
                    if (auto cl = final_url.resolve(f->content_location); cl && cl->origin() == final_url.origin()) {
                        base = std::move(*cl);
                    }
                }
                auto r = Manifest::parse({reinterpret_cast<const uint8_t*>(f->body.data()), f->body.size()}, base);
                if (r.ok()) {
                    nav.manifest = std::move(r.manifest);
                    return nav;
                }
                if (r.error != ManifestError::NotAManifest || type == kManifestMediaType) {
                    return fail(manifest_error(r.error), r.message);
                }
            } else if (type == "text/html" || type == "application/xhtml+xml") {
                if (auto href = find_webspace_link(f->body)) {
                    UrlError e = UrlError::None;
                    next = final_url.resolve(*href, &e);
                    if (!next) return fail(url_error(e), "bad <link rel=webspace>: " + *href);
                }
            }
        } else if (f->status != 404 && f->status != 410) {
            return fail(NavError::HttpError, "the server answered HTTP " + std::to_string(f->status));
        }

        if (!next) next = try_index(final_url);
        if (!next) {
            if (nav.error != NavError::None) return nav;  // the index fetch failed hard
            return fail(NavError::NotFound, "no space at " + start->without_fragment());
        }
        if (++hops > kMaxNavigationHops) return fail(NavError::TooManyRedirects, "more than 5 redirects");
        url = std::move(*next);
    }
}

void History::visit(const std::string& url) {
    if (!items_.empty() && items_[pos_].url == url) return;  // reload, not a new entry
    if (!items_.empty()) items_.resize(pos_ + 1);
    items_.push_back({url, {}});
    if (items_.size() > max_) items_.erase(items_.begin());
    pos_ = items_.size() - 1;
}

void History::replace(const std::string& url) {
    if (items_.empty()) {
        visit(url);
        return;
    }
    items_[pos_].url = url;
}

std::string History::back() {
    if (!can_back()) return {};
    return items_[--pos_].url;
}

std::string History::forward() {
    if (!can_forward()) return {};
    return items_[++pos_].url;
}

void History::set_state(std::string state) {
    if (!items_.empty()) items_[pos_].state = std::move(state);
}

const std::string& History::state() const {
    static const std::string empty;
    return items_.empty() ? empty : items_[pos_].state;
}

}  // namespace webspace::core
