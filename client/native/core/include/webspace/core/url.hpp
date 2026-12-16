#pragma once
// URLs for spaces (spec: "URL scheme and space resolution").
//
// Url::from_input() turns what a person types into the address bar, or what
// the OS hands over as a webspace:// deep link, into a normalised http(s)
// URL. Url::parse() reads an absolute URL as is; resolve() applies a
// relative reference (RFC 3986 section 5), as manifests and portals use.
//
// Rules:
//   - webspace:// is an alias of https://.
//   - No scheme: https://, except for LAN and localhost hosts, which default
//     to http:// (a local wsd usually has no certificate).
//   - http:// is accepted only for LAN and localhost hosts; is_secure() is
//     false for those so the shell can show a "not secure" badge.
//   - Scheme and host are lower-cased, the default port is dropped, an empty
//     path becomes "/", dot segments are removed and percent-escapes are
//     upper-cased.
//   - User info (user:pass@host) and non-ASCII host names are refused.

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace webspace::core {

enum class UrlError {
    None,
    Empty,
    BadScheme,     // not http, https or webspace
    BadHost,       // empty, invalid characters, or non-ASCII
    BadPort,       // not a number in 1..65535
    UserInfo,      // user:pass@ is not allowed
    NotSecure,     // http:// to a host that is not on the LAN
    BadReference,  // a relative reference that cannot be resolved
};

const char* to_string(UrlError e);

class Url {
public:
    // Parses an absolute http(s) or webspace URL. No guessing.
    static std::optional<Url> parse(std::string_view text, UrlError* error = nullptr);

    // Parses address-bar input: adds a scheme when missing, then parse().
    static std::optional<Url> from_input(std::string_view input, UrlError* error = nullptr);

    // Resolves a reference (absolute or relative) against this URL.
    std::optional<Url> resolve(std::string_view reference, UrlError* error = nullptr) const;

    const std::string& scheme() const { return scheme_; }      // "https" or "http"
    const std::string& host() const { return host_; }          // lower case; IPv6 without brackets
    uint16_t port() const { return port_; }                    // explicit or default
    const std::string& path() const { return path_; }          // starts with "/"
    const std::string& query() const { return query_; }        // without "?"; empty if none
    const std::string& fragment() const { return fragment_; }  // without "#"; names a spawn point
    bool has_query() const { return has_query_; }
    bool has_fragment() const { return has_fragment_; }

    // True for https, false for LAN http.
    bool is_secure() const { return scheme_ == "https"; }

    // "https://example.com" or "http://192.168.1.20:8080": scheme, host and
    // port, the key for cache, settings and identity.
    std::string origin() const;

    // The full normalised URL.
    std::string str() const;

    // The URL without its fragment: what is actually fetched.
    std::string without_fragment() const;

    // True for localhost, *.local, loopback and private IPv4/IPv6 addresses.
    static bool is_local_host(std::string_view host);

    friend bool operator==(const Url& a, const Url& b) { return a.str() == b.str(); }

private:
    std::string scheme_;
    std::string host_;
    uint16_t port_ = 0;
    std::string path_ = "/";
    std::string query_;
    std::string fragment_;
    bool has_query_ = false;
    bool has_fragment_ = false;
};

// Removes "." and ".." segments (RFC 3986 section 5.2.4).
std::string remove_dot_segments(std::string_view path);

}  // namespace webspace::core
