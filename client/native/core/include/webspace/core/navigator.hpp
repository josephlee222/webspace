#pragma once
// Navigator: from what the person typed to a validated manifest (spec "URL
// scheme and space resolution").
//
//   1. Normalise the input (Url::from_input) and keep the #fragment (spawn).
//   2. GET it with Accept: application/webspace+json.
//   3. An HTML answer is searched for <link rel="webspace" href="...">.
//   4. Otherwise /.well-known/webspace on the same origin is asked for an
//      entry whose path matches.
//   5. At most 5 redirects and link hops in total. A manifest served by
//      content negotiation names its own URL with Content-Location (same
//      origin only); relative asset URLs resolve against that.
//
// resolve() blocks; run it on a worker thread. History is a plain
// back/forward list for the shell.

#include <atomic>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "webspace/core/http.hpp"
#include "webspace/core/manifest.hpp"
#include "webspace/core/url.hpp"

namespace webspace::core {

enum class NavError {
    None,
    BadAddress,       // the input is not a URL
    NotSecure,        // http:// to a host off the LAN
    NotFound,         // no space at this address
    Network,          // could not reach the server
    HttpError,        // the server answered with an error
    TooLarge,         // the manifest is over the size cap
    UpdateNeeded,     // the space needs a newer client
    InvalidManifest,  // a manifest, but broken
    TooManyRedirects,
    OtherSite,  // on another server, which this navigator does not open
    Cancelled,
};

const char* to_string(NavError e);

struct Navigation {
    NavError error = NavError::None;
    std::string message;
    int http_status = 0;
    std::optional<Url> requested;      // the normalised input, with fragment
    std::string address;               // the page after HTTP redirects, with the requested
                                       // fragment: what the address bar and history show
    std::optional<Manifest> manifest;  // set on success
    std::string fragment;              // spawn point named by the URL
    bool ok() const { return error == NavError::None; }
};

inline constexpr int kMaxNavigationHops = 5;
inline constexpr size_t kMaxPageBytes = 1 << 20;  // HTML scanned for the link tag

class Navigator {
public:
    // site: the only origin (Url::origin()) to open spaces from; "" opens any.
    // In a browser the app belongs to one server's page, and an address
    // elsewhere, asked for or redirected to, ends as OtherSite with `address`
    // set, for the browser to go there itself.
    explicit Navigator(HttpTransport& transport, std::string site = {}) : http_(transport), site_(std::move(site)) {}

    // cancel, if given, is polled during transfers.
    Navigation resolve(std::string_view input, const std::atomic<bool>* cancel = nullptr);

private:
    HttpTransport& http_;
    std::string site_;
};

// The href of the first <link rel="webspace"> in an HTML page, or nothing.
// A small tolerant scanner, not an HTML parser: attribute order, quoting
// style and case do not matter; rel may list several tokens.
std::optional<std::string> find_webspace_link(std::string_view html);

// Picks the manifest reference for `path` from a /.well-known/webspace index
// ("webspace-index/1"). Paths match with or without a trailing slash.
std::optional<std::string> find_in_index(std::string_view index_json, std::string_view path);

// Back/forward list. Visiting a new URL drops the forward entries.
//
// Each entry can carry an opaque state string: when the person leaves a space
// through a portal, the shell stores where to stand on return, so Back lands
// at the portal they left through rather than at the spawn.
class History {
public:
    explicit History(size_t max = 100) : max_(max) {}
    void visit(const std::string& url);
    // Replaces the current entry's URL (e.g. a redirect landed elsewhere).
    void replace(const std::string& url);
    bool can_back() const { return pos_ > 0; }
    bool can_forward() const { return pos_ + 1 < items_.size(); }
    // Moves and returns the new current URL; empty when not possible.
    std::string back();
    std::string forward();
    std::string current() const { return items_.empty() ? std::string() : items_[pos_].url; }
    size_t size() const { return items_.size(); }

    // State of the current entry; empty when none was set.
    void set_state(std::string state);
    const std::string& state() const;

private:
    struct Entry {
        std::string url;
        std::string state;
    };
    std::vector<Entry> items_;
    size_t pos_ = 0;
    size_t max_;
};

}  // namespace webspace::core
