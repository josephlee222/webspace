#include "webspace/core/url.hpp"

#include <array>
#include <charconv>

namespace webspace::core {

const char* to_string(UrlError e) {
    switch (e) {
        case UrlError::None:
            return "ok";
        case UrlError::Empty:
            return "empty address";
        case UrlError::BadScheme:
            return "only https://, webspace:// and LAN http:// addresses are supported";
        case UrlError::BadHost:
            return "invalid host name";
        case UrlError::BadPort:
            return "invalid port";
        case UrlError::UserInfo:
            return "addresses with a user name or password are not allowed";
        case UrlError::NotSecure:
            return "http:// is only allowed for LAN and localhost addresses";
        case UrlError::BadReference:
            return "invalid link";
    }
    return "unknown error";
}

namespace {

constexpr char kHex[] = "0123456789ABCDEF";

bool is_alpha(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}
bool is_digit(char c) {
    return c >= '0' && c <= '9';
}
bool is_hex(char c) {
    return is_digit(c) || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}
char lower(char c) {
    return (c >= 'A' && c <= 'Z') ? static_cast<char>(c - 'A' + 'a') : c;
}
char upper(char c) {
    return (c >= 'a' && c <= 'z') ? static_cast<char>(c - 'a' + 'A') : c;
}

std::string_view trim(std::string_view s) {
    while (!s.empty() && static_cast<unsigned char>(s.front()) <= ' ') s.remove_prefix(1);
    while (!s.empty() && static_cast<unsigned char>(s.back()) <= ' ') s.remove_suffix(1);
    return s;
}

// Characters kept as they are in paths, queries and fragments (RFC 3986
// unreserved + sub-delims + ":@/?"). Everything else is percent-encoded.
bool keep_raw(char c) {
    if (is_alpha(c) || is_digit(c)) return true;
    switch (c) {
        case '-':
        case '.':
        case '_':
        case '~':
        case '!':
        case '$':
        case '&':
        case '\'':
        case '(':
        case ')':
        case '*':
        case '+':
        case ',':
        case ';':
        case '=':
        case ':':
        case '@':
        case '/':
        case '?':
            return true;
        default:
            return false;
    }
}

// Percent-encodes bytes outside keep_raw and upper-cases existing escapes.
std::string normalise_part(std::string_view s) {
    std::string out;
    out.reserve(s.size());
    for (size_t i = 0; i < s.size(); ++i) {
        char c = s[i];
        if (c == '%' && i + 2 < s.size() && is_hex(s[i + 1]) && is_hex(s[i + 2])) {
            out += '%';
            out += upper(s[i + 1]);
            out += upper(s[i + 2]);
            i += 2;
        } else if (keep_raw(c)) {
            out += c;
        } else {
            auto b = static_cast<unsigned char>(c);
            out += '%';
            out += kHex[b >> 4];
            out += kHex[b & 15];
        }
    }
    return out;
}

bool parse_ipv4(std::string_view h, std::array<int, 4>& o) {
    int part = 0;
    size_t i = 0;
    while (part < 4) {
        size_t start = i;
        int v = 0;
        while (i < h.size() && is_digit(h[i]) && i - start < 3) v = v * 10 + (h[i++] - '0');
        if (i == start || v > 255) return false;
        o[static_cast<size_t>(part++)] = v;
        if (part < 4) {
            if (i >= h.size() || h[i] != '.') return false;
            ++i;
        }
    }
    return i == h.size();
}

bool valid_ipv6(std::string_view h) {
    if (h.empty() || h.size() > 45) return false;
    int colons = 0;
    for (char c : h) {
        if (c == ':')
            ++colons;
        else if (!is_hex(c) && c != '.')
            return false;
    }
    return colons >= 2 && colons <= 7;
}

bool valid_hostname(std::string_view h) {
    if (h.empty() || h.size() > 253) return false;
    size_t label = 0;
    for (char c : h) {
        if (static_cast<unsigned char>(c) >= 0x80) return false;  // IDN: not supported yet
        if (c == '.') {
            if (label == 0) return false;
            label = 0;
            continue;
        }
        if (!is_alpha(c) && !is_digit(c) && c != '-' && c != '_') return false;
        if (++label > 63) return false;
    }
    return true;
}

uint16_t default_port(std::string_view scheme) {
    return scheme == "http" ? 80 : 443;
}

size_t find_scheme_end(std::string_view s) {
    // scheme = ALPHA *( ALPHA / DIGIT / "+" / "-" / "." ) ":"
    if (s.empty() || !is_alpha(s[0])) return std::string_view::npos;
    for (size_t i = 1; i < s.size(); ++i) {
        char c = s[i];
        if (c == ':') return i;
        if (!is_alpha(c) && !is_digit(c) && c != '+' && c != '-' && c != '.') return std::string_view::npos;
    }
    return std::string_view::npos;
}

bool fail(UrlError* out, UrlError e) {
    if (out) *out = e;
    return false;
}

}  // namespace

std::string remove_dot_segments(std::string_view in) {
    std::string out;
    std::string_view s = in;
    while (!s.empty()) {
        if (s.starts_with("../"))
            s.remove_prefix(3);
        else if (s.starts_with("./"))
            s.remove_prefix(2);
        else if (s.starts_with("/./"))
            s.remove_prefix(2);
        else if (s == "/.")
            s = "/";
        else if (s.starts_with("/../") || s == "/..") {
            s = s.size() == 3 ? std::string_view("/") : s.substr(3);
            auto cut = out.rfind('/');
            out.erase(cut == std::string::npos ? 0 : cut);
        } else if (s == "." || s == "..") {
            s = {};
        } else {
            size_t next = s.find('/', s[0] == '/' ? 1 : 0);
            if (next == std::string_view::npos) next = s.size();
            out.append(s.substr(0, next));
            s.remove_prefix(next);
        }
    }
    return out;
}

bool Url::is_local_host(std::string_view host) {
    std::string h;
    for (char c : host) h += lower(c);
    if (h == "localhost" || h.ends_with(".localhost") || h.ends_with(".local")) return true;
    std::array<int, 4> ip{};
    if (parse_ipv4(h, ip)) {
        return ip[0] == 127 || ip[0] == 10 || (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31) ||
               (ip[0] == 192 && ip[1] == 168) || (ip[0] == 169 && ip[1] == 254);
    }
    if (valid_ipv6(h)) {
        if (h == "::1") return true;
        return h.starts_with("fc") || h.starts_with("fd") ||
               (h.size() >= 4 && h.starts_with("fe") && (h[2] == '8' || h[2] == '9' || h[2] == 'a' || h[2] == 'b'));
    }
    return false;
}

std::optional<Url> Url::parse(std::string_view text, UrlError* error) {
    if (error) *error = UrlError::None;
    std::string_view s = trim(text);
    if (s.empty()) {
        fail(error, UrlError::Empty);
        return std::nullopt;
    }
    size_t colon = find_scheme_end(s);
    if (colon == std::string_view::npos || s.substr(colon, 3) != "://") {
        fail(error, UrlError::BadScheme);
        return std::nullopt;
    }
    Url u;
    for (char c : s.substr(0, colon)) u.scheme_ += lower(c);
    if (u.scheme_ == "webspace") u.scheme_ = "https";
    if (u.scheme_ != "https" && u.scheme_ != "http") {
        fail(error, UrlError::BadScheme);
        return std::nullopt;
    }
    s.remove_prefix(colon + 3);

    size_t auth_end = s.find_first_of("/?#");
    std::string_view auth = s.substr(0, auth_end);
    std::string_view rest = auth_end == std::string_view::npos ? std::string_view{} : s.substr(auth_end);
    if (auth.find('@') != std::string_view::npos) {
        fail(error, UrlError::UserInfo);
        return std::nullopt;
    }

    std::string_view host, port;
    if (auth.starts_with('[')) {
        size_t close = auth.find(']');
        if (close == std::string_view::npos) {
            fail(error, UrlError::BadHost);
            return std::nullopt;
        }
        host = auth.substr(1, close - 1);
        std::string_view after = auth.substr(close + 1);
        if (!after.empty()) {
            if (after[0] != ':') {
                fail(error, UrlError::BadHost);
                return std::nullopt;
            }
            port = after.substr(1);
        }
        if (!valid_ipv6(host)) {
            fail(error, UrlError::BadHost);
            return std::nullopt;
        }
    } else {
        size_t pc = auth.rfind(':');
        host = auth.substr(0, pc);
        if (pc != std::string_view::npos) port = auth.substr(pc + 1);
        if (!valid_hostname(host)) {
            fail(error, UrlError::BadHost);
            return std::nullopt;
        }
    }
    for (char c : host) u.host_ += lower(c);
    if (u.host_.ends_with('.') && u.host_.size() > 1) u.host_.pop_back();

    u.port_ = default_port(u.scheme_);
    if (!port.empty()) {
        unsigned v = 0;
        auto [p, ec] = std::from_chars(port.data(), port.data() + port.size(), v);
        if (ec != std::errc() || p != port.data() + port.size() || v == 0 || v > 65535) {
            fail(error, UrlError::BadPort);
            return std::nullopt;
        }
        u.port_ = static_cast<uint16_t>(v);
    }
    if (u.scheme_ == "http" && !is_local_host(u.host_)) {
        fail(error, UrlError::NotSecure);
        return std::nullopt;
    }

    size_t hash = rest.find('#');
    if (hash != std::string_view::npos) {
        u.has_fragment_ = true;
        u.fragment_ = normalise_part(rest.substr(hash + 1));
        rest = rest.substr(0, hash);
    }
    size_t q = rest.find('?');
    if (q != std::string_view::npos) {
        u.has_query_ = true;
        u.query_ = normalise_part(rest.substr(q + 1));
        rest = rest.substr(0, q);
    }
    u.path_ = remove_dot_segments(normalise_part(rest));
    if (u.path_.empty() || u.path_[0] != '/') u.path_.insert(0, "/");
    return u;
}

std::optional<Url> Url::from_input(std::string_view input, UrlError* error) {
    std::string_view s = trim(input);
    if (s.empty()) {
        fail(error, UrlError::Empty);
        return std::nullopt;
    }
    size_t colon = find_scheme_end(s);
    if (colon != std::string_view::npos && s.substr(colon, 3) == "://") return parse(s, error);
    // No scheme: look at the host to pick one.
    std::string_view auth = s.substr(0, s.find_first_of("/?#"));
    std::string_view host = auth;
    if (host.starts_with('[')) {
        host = host.substr(1, host.find(']') == std::string_view::npos ? 0 : host.find(']') - 1);
    } else if (size_t pc = host.rfind(':'); pc != std::string_view::npos) {
        host = host.substr(0, pc);
    }
    std::string full = is_local_host(host) ? "http://" : "https://";
    full.append(s);
    return parse(full, error);
}

std::optional<Url> Url::resolve(std::string_view reference, UrlError* error) const {
    if (error) *error = UrlError::None;
    std::string_view r = trim(reference);
    size_t colon = find_scheme_end(r);
    if (colon != std::string_view::npos) {
        // Absolute reference (RFC 3986 5.2.2: scheme present).
        if (r.substr(colon, 3) != "://") {
            fail(error, UrlError::BadScheme);
            return std::nullopt;
        }
        return parse(r, error);
    }
    if (r.starts_with("//")) return parse(scheme_ + ":" + std::string(r), error);

    Url u = *this;
    u.has_fragment_ = false;
    u.fragment_.clear();
    std::string_view frag;
    bool has_frag = false;
    if (size_t h = r.find('#'); h != std::string_view::npos) {
        frag = r.substr(h + 1);
        has_frag = true;
        r = r.substr(0, h);
    }
    std::string_view query;
    bool has_q = false;
    if (size_t q = r.find('?'); q != std::string_view::npos) {
        query = r.substr(q + 1);
        has_q = true;
        r = r.substr(0, q);
    }
    if (r.empty()) {
        if (has_q) {
            u.has_query_ = true;
            u.query_ = normalise_part(query);
        }
    } else {
        std::string merged;
        if (r[0] == '/') {
            merged = std::string(r);
        } else {
            size_t slash = path_.rfind('/');
            merged = path_.substr(0, slash + 1);
            merged.append(r);
        }
        u.path_ = remove_dot_segments(normalise_part(merged));
        if (u.path_.empty() || u.path_[0] != '/') u.path_.insert(0, "/");
        u.has_query_ = has_q;
        u.query_ = has_q ? normalise_part(query) : std::string();
    }
    if (has_frag) {
        u.has_fragment_ = true;
        u.fragment_ = normalise_part(frag);
    }
    return u;
}

std::string Url::origin() const {
    std::string o = scheme_ + "://";
    if (host_.find(':') != std::string::npos) {
        o += '[' + host_ + ']';
    } else {
        o += host_;
    }
    if (port_ != default_port(scheme_)) o += ':' + std::to_string(port_);
    return o;
}

std::string Url::without_fragment() const {
    std::string s = origin() + path_;
    if (has_query_) s += '?' + query_;
    return s;
}

std::string Url::str() const {
    std::string s = without_fragment();
    if (has_fragment_) s += '#' + fragment_;
    return s;
}

}  // namespace webspace::core
