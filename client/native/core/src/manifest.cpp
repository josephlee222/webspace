#include "webspace/core/manifest.hpp"

#include <yyjson.h>

#include <algorithm>
#include <cctype>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <initializer_list>
#include <memory>
#include <string_view>
#include <unordered_map>
#include <utility>

#include "webspace/core/sha256.hpp"
#include "webspace/proto/contract_generated.h"

namespace webspace::core {

const char* to_string(ManifestError e) {
    switch (e) {
        case ManifestError::None:
            return "none";
        case ManifestError::TooLarge:
            return "too large";
        case ManifestError::InvalidJson:
            return "invalid JSON";
        case ManifestError::NotAManifest:
            return "not a webspace manifest";
        case ManifestError::UpdateNeeded:
            return "update needed";
        case ManifestError::MissingField:
            return "missing field";
        case ManifestError::InvalidField:
            return "invalid field";
        case ManifestError::OriginNotAllowed:
            return "origin not allowed";
    }
    return "unknown";
}

bool parse_version(std::string_view s, Version& out) {
    int parts[3] = {0, 0, 0};
    size_t i = 0;
    for (int n = 0; n < 3; ++n) {
        const char* first = s.data() + i;
        const char* last = s.data() + s.size();
        auto [p, ec] = std::from_chars(first, last, parts[n]);
        if (ec != std::errc() || p == first || parts[n] < 0) return false;
        i = static_cast<size_t>(p - s.data());
        if (i == s.size()) break;
        if (s[i] != '.' || n == 2) return false;
        ++i;
        if (i == s.size()) return false;  // "1." is not a version
    }
    out = {parts[0], parts[1], parts[2]};
    return true;
}

int compare(const Version& a, const Version& b) {
    if (a.major != b.major) return a.major < b.major ? -1 : 1;
    if (a.minor != b.minor) return a.minor < b.minor ? -1 : 1;
    if (a.patch != b.patch) return a.patch < b.patch ? -1 : 1;
    return 0;
}

bool Manifest::allows_origin(const Url& u) const {
    const std::string o = u.origin();
    if (o == url.origin()) return true;
    for (const auto& a : asset_origins) {
        if (a == o) return true;
    }
    return false;
}

namespace {

struct DocDeleter {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
};

// Collects the first error; every reader returns false once one is set.
class Reader {
public:
    explicit Reader(Manifest& m) : m_(m) {}

    ManifestError error = ManifestError::None;
    std::string message;

    bool fail(ManifestError e, std::string msg) {
        if (error == ManifestError::None) {
            error = e;
            message = std::move(msg);
        }
        return false;
    }

    // Optional string field. False only when present and not a string.
    bool str(yyjson_val* obj, const char* key, const std::string& where, std::string& out) {
        yyjson_val* v = yyjson_obj_get(obj, key);
        if (!v) return true;
        if (!yyjson_is_str(v)) return fail(ManifestError::InvalidField, where + key + " must be a string");
        out.assign(yyjson_get_str(v), yyjson_get_len(v));
        return true;
    }

    bool url(std::string_view ref, const std::string& field, Url& out) {
        UrlError ue = UrlError::None;
        auto u = m_.url.resolve(ref, &ue);
        if (!u) return fail(ManifestError::InvalidField, field + ": " + to_string(ue));
        out = std::move(*u);
        return true;
    }

    // An asset URL must also be on an allowed origin.
    bool asset_url(std::string_view ref, const std::string& field, Url& out) {
        if (!url(ref, field, out)) return false;
        if (!m_.allows_origin(out)) {
            return fail(ManifestError::OriginNotAllowed,
                        field + ": " + out.origin() + " is not listed in assetOrigins");
        }
        return true;
    }

    bool asset(yyjson_val* v, const std::string& field, ManifestAsset& out) {
        if (!yyjson_is_obj(v)) return fail(ManifestError::InvalidField, field + " must be an object");
        yyjson_val* u = yyjson_obj_get(v, "url");
        if (!u) return fail(ManifestError::MissingField, field + ".url is required");
        if (!yyjson_is_str(u)) return fail(ManifestError::InvalidField, field + ".url must be a string");
        if (!asset_url({yyjson_get_str(u), yyjson_get_len(u)}, field + ".url", out.url)) return false;

        if (yyjson_val* h = yyjson_obj_get(v, "sha256")) {
            std::string_view hex =
                yyjson_is_str(h) ? std::string_view{yyjson_get_str(h), yyjson_get_len(h)} : std::string_view{};
            if (!Sha256::is_hex_digest(hex)) {
                return fail(ManifestError::InvalidField, field + ".sha256 must be 64 hex digits");
            }
            out.sha256.assign(hex);
            for (auto& c : out.sha256) {
                if (c >= 'A' && c <= 'F') c = static_cast<char>(c - 'A' + 'a');
            }
        }
        if (yyjson_val* b = yyjson_obj_get(v, "bytes")) {
            if (!yyjson_is_uint(b)) {
                return fail(ManifestError::InvalidField, field + ".bytes must be a non-negative integer");
            }
            out.bytes = yyjson_get_uint(b);
        }
        return true;
    }

    bool vec3(yyjson_val* v, const std::string& field, std::array<double, 3>& out) {
        if (!yyjson_is_arr(v) || yyjson_arr_size(v) != 3) {
            return fail(ManifestError::InvalidField, field + " must be [x, y, z]");
        }
        for (size_t i = 0; i < 3; ++i) {
            yyjson_val* n = yyjson_arr_get(v, i);
            if (!yyjson_is_num(n)) return fail(ManifestError::InvalidField, field + " must hold numbers");
            out[i] = yyjson_get_num(n);
            if (!std::isfinite(out[i])) return fail(ManifestError::InvalidField, field + " must be finite");
        }
        return true;
    }

private:
    Manifest& m_;
};

bool read_scene(Reader& r, yyjson_val* scene, Manifest& m) {
    if (!scene) return r.fail(ManifestError::MissingField, "scene is required");
    if (!yyjson_is_obj(scene)) return r.fail(ManifestError::InvalidField, "scene must be an object");
    yyjson_val* mobile = yyjson_obj_get(scene, "mobile");
    yyjson_val* desktop = yyjson_obj_get(scene, "desktop");
    if (!mobile && !desktop) return r.asset(scene, "scene", m.scene);
    // Tiered: the mobile scene is the baseline every device can load.
    if (!mobile) return r.fail(ManifestError::MissingField, "scene.mobile is required when scene.desktop is set");
    if (!r.asset(mobile, "scene.mobile", m.scene)) return false;
    if (desktop) {
        m.scene_desktop.emplace();
        if (!r.asset(desktop, "scene.desktop", *m.scene_desktop)) return false;
    }
    return true;
}

bool read_realtime(Reader& r, yyjson_val* rt, Manifest& m) {
    if (!rt) return true;
    if (!yyjson_is_obj(rt)) return r.fail(ManifestError::InvalidField, "realtime must be an object");
    std::string session;
    if (!r.str(rt, "session", "realtime.", session)) return false;
    if (session.empty()) return true;
    Url u;
    if (!r.url(session, "realtime.session", u)) return false;
    // The identity key is per origin (the manifest's), so the session API
    // must be on that origin too: a manifest cannot point it elsewhere.
    if (u.origin() != m.url.origin()) {
        return r.fail(ManifestError::InvalidField, "realtime.session must be on the manifest's origin");
    }
    m.realtime_session = std::move(u);
    return true;
}

// Whether a credit's address is one the app may offer to open: a host with a
// path, never a scheme.
bool is_credit_address(std::string_view s) {
    return !s.empty() && s.size() <= contract::kMaxCreditAddress && s.find("//") == std::string_view::npos &&
           std::all_of(s.begin(), s.end(), [](char c) {
               return std::isalnum(static_cast<unsigned char>(c)) != 0 ||
                      std::string_view("-._:/[]").find(c) != std::string_view::npos;
           });
}

// Tolerant: a credit the app can't read is left out, never a reason not to
// open the space.
void read_credits(yyjson_val* v, Manifest& m) {
    const auto text = [](yyjson_val* c, const char* key) {
        yyjson_val* s = yyjson_obj_get(c, key);
        return yyjson_is_str(s) ? std::string(yyjson_get_str(s), yyjson_get_len(s)) : std::string();
    };
    size_t i = 0;
    size_t n = 0;
    yyjson_val* c = nullptr;
    yyjson_arr_foreach(v, i, n, c) {
        if (m.credits.size() >= contract::kMaxCredits) return;
        ManifestCredit credit{text(c, "title"), text(c, "by"), text(c, "address")};
        // Lengths are in characters, of at most 4 bytes each.
        if (credit.title.empty() || credit.title.size() > 4 * contract::kMaxCreditTitle) continue;
        if (credit.by.size() > 4 * contract::kMaxNameLen) credit.by.clear();
        if (!is_credit_address(credit.address)) credit.address.clear();
        m.credits.push_back(std::move(credit));
    }
}

void read_logic(yyjson_val* v, Manifest& m) {
    if (!yyjson_is_str(v)) return;
    auto u = m.url.resolve({yyjson_get_str(v), yyjson_get_len(v)});
    if (u && u->origin() == m.url.origin()) m.logic = std::move(*u);
}

// Optional "#rrggbb" field, stored in lower case.
bool read_colour(Reader& r, yyjson_val* obj, const char* key, const std::string& where, std::string& out) {
    std::string v;
    if (!r.str(obj, key, where, v)) return false;
    if (v.empty()) return true;
    const bool hex = v.size() == 7 && v[0] == '#' && std::all_of(v.begin() + 1, v.end(), [](char c) {
                         return std::isxdigit(static_cast<unsigned char>(c)) != 0;
                     });
    if (!hex) return r.fail(ManifestError::InvalidField, where + key + " must be a colour like #ff5fa2");
    std::transform(v.begin(), v.end(), v.begin(),
                   [](char c) { return static_cast<char>(std::tolower(static_cast<unsigned char>(c))); });
    out = std::move(v);
    return true;
}

// Optional number in [lo, hi].
bool read_number(Reader& r, yyjson_val* obj, const char* key, const std::string& where, double lo, double hi,
                 std::optional<double>& out) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    if (!v) return true;
    const double n = yyjson_is_num(v) ? yyjson_get_num(v) : NAN;
    if (!std::isfinite(n) || n < lo || n > hi) {
        char range[64];
        std::snprintf(range, sizeof range, " must be a number from %g to %g", lo, hi);
        return r.fail(ManifestError::InvalidField, where + key + range);
    }
    out = n;
    return true;
}

// Optional "covers": a list of other chunk ids (checked once every chunk is read).
bool read_covers(Reader& r, yyjson_val* c, const std::string& field, ManifestChunk& out) {
    yyjson_val* covers = yyjson_obj_get(c, "covers");
    if (!covers) return true;
    if (!yyjson_is_arr(covers))
        return r.fail(ManifestError::InvalidField, field + ".covers must be a list of chunk ids");
    if (yyjson_arr_size(covers) > contract::kMaxChunkCovers) {
        return r.fail(ManifestError::InvalidField,
                      field + ".covers has more than " + std::to_string(contract::kMaxChunkCovers) + " ids");
    }
    size_t i = 0, max = 0;
    yyjson_val* v = nullptr;
    yyjson_arr_foreach(covers, i, max, v) {
        if (!yyjson_is_str(v) || yyjson_get_len(v) == 0) {
            return r.fail(ManifestError::InvalidField, field + ".covers must be a list of chunk ids");
        }
        std::string id(yyjson_get_str(v), yyjson_get_len(v));
        if (id == out.id) return r.fail(ManifestError::InvalidField, field + ".covers names the chunk itself");
        if (std::find(out.covers.begin(), out.covers.end(), id) != out.covers.end()) {
            return r.fail(ManifestError::InvalidField, field + ".covers names \"" + id + "\" twice");
        }
        out.covers.push_back(std::move(id));
    }
    return true;
}

// Ids are unique, covers name existing chunks and never loop back.
bool check_chunk_links(Reader& r, const Manifest& m) {
    std::unordered_map<std::string_view, size_t> index;
    index.reserve(m.chunks.size());
    for (size_t i = 0; i < m.chunks.size(); ++i) {
        if (!index.emplace(m.chunks[i].id, i).second) {
            return r.fail(ManifestError::InvalidField,
                          "chunks[" + std::to_string(i) + "].id \"" + m.chunks[i].id + "\" is used twice");
        }
    }
    std::vector<std::vector<size_t>> links(m.chunks.size());
    for (size_t i = 0; i < m.chunks.size(); ++i) {
        for (const std::string& id : m.chunks[i].covers) {
            auto it = index.find(id);
            if (it == index.end()) {
                return r.fail(ManifestError::InvalidField,
                              "chunks[" + std::to_string(i) + "].covers names unknown chunk \"" + id + "\"");
            }
            links[i].push_back(it->second);
        }
    }
    // Iterative depth-first search: 0 unseen, 1 on the path, 2 done.
    std::vector<uint8_t> state(m.chunks.size(), 0);
    std::vector<std::pair<size_t, size_t>> stack;
    for (size_t start = 0; start < m.chunks.size(); ++start) {
        if (state[start] || links[start].empty()) continue;
        stack.emplace_back(start, 0);
        state[start] = 1;
        while (!stack.empty()) {
            auto& [node, next] = stack.back();
            if (next == links[node].size()) {
                state[node] = 2;
                stack.pop_back();
                continue;
            }
            const size_t to = links[node][next++];
            if (state[to] == 1) {
                return r.fail(ManifestError::InvalidField, "chunks covers loop back to \"" + m.chunks[to].id + "\"");
            }
            if (state[to] == 0) {
                state[to] = 1;
                stack.emplace_back(to, 0);
            }
        }
    }
    return true;
}

bool read_chunks(Reader& r, yyjson_val* chunks, Manifest& m) {
    if (!chunks) return true;
    if (!yyjson_is_arr(chunks)) return r.fail(ManifestError::InvalidField, "chunks must be an array");
    const size_t n = yyjson_arr_size(chunks);
    if (n > contract::kMaxChunks) {
        return r.fail(ManifestError::InvalidField,
                      "chunks has more than " + std::to_string(contract::kMaxChunks) + " entries");
    }
    m.chunks.reserve(n);
    size_t i = 0, max = 0;
    yyjson_val* c = nullptr;
    yyjson_arr_foreach(chunks, i, max, c) {
        const std::string field = "chunks[" + std::to_string(i) + "]";
        ManifestChunk& out = m.chunks.emplace_back();
        if (!r.asset(c, field, out.asset)) return false;
        yyjson_val* id = yyjson_obj_get(c, "id");
        if (!yyjson_is_str(id) || yyjson_get_len(id) == 0) {
            return r.fail(ManifestError::MissingField, field + ".id is required");
        }
        out.id.assign(yyjson_get_str(id), yyjson_get_len(id));
        yyjson_val* b = yyjson_obj_get(c, "bounds");
        if (!yyjson_is_arr(b) || yyjson_arr_size(b) != 2) {
            return r.fail(ManifestError::InvalidField, field + ".bounds must be [[min], [max]]");
        }
        if (!r.vec3(yyjson_arr_get(b, 0), field + ".bounds[0]", out.min)) return false;
        if (!r.vec3(yyjson_arr_get(b, 1), field + ".bounds[1]", out.max)) return false;
        for (int k = 0; k < 3; ++k) {
            if (out.min[k] > out.max[k]) return r.fail(ManifestError::InvalidField, field + ".bounds min is above max");
        }
        std::optional<double> load, free_at;
        const std::string where = field + ".";
        if (!read_number(r, c, "load", where, 1.0, contract::kMaxChunkRadius, load) ||
            !read_number(r, c, "free", where, 1.0, contract::kMaxChunkRadius, free_at)) {
            return false;
        }
        out.load = load.value_or(contract::kDefaultChunkLoad);
        out.free = free_at.value_or(std::min(out.load * contract::kChunkFreeFactor, contract::kMaxChunkRadius));
        if (out.free < out.load) return r.fail(ManifestError::InvalidField, field + ".free must be at least load");
        if (!read_covers(r, c, field, out)) return false;
    }
    return check_chunk_links(r, m);
}

// Optional object member; false (with the error set) when it is not an object.
bool object_at(Reader& r, yyjson_val* obj, const char* key, const std::string& where, yyjson_val*& out) {
    out = yyjson_obj_get(obj, key);
    if (out && !yyjson_is_obj(out)) return r.fail(ManifestError::InvalidField, where + key + " must be an object");
    return true;
}

// One of the names this client knows, else empty (a newer manifest's value
// falls back to the default instead of failing the space).
std::string known(std::string v, std::span<const char* const> names) {
    for (const char* n : names) {
        if (v == n) return v;
    }
    return {};
}

bool read_look(Reader& r, yyjson_val* env, Look& look) {
    const std::string e = "environment.";
    yyjson_val* sky = nullptr;
    yyjson_val* sun = nullptr;
    yyjson_val* ambient = nullptr;
    yyjson_val* fog = nullptr;
    yyjson_val* weather = nullptr;
    if (!object_at(r, env, "sky_colors", e, sky) || !object_at(r, env, "sun", e, sun) ||
        !object_at(r, env, "ambient", e, ambient) || !object_at(r, env, "fog", e, fog) ||
        !object_at(r, env, "weather", e, weather)) {
        return false;
    }
    if (weather) {
        const std::string w = e + "weather.";
        if (!read_number(r, weather, "rain", w, 0.0, 1.0, look.weather.rain) ||
            !read_number(r, weather, "wet", w, 0.0, 1.0, look.weather.wet) ||
            !read_number(r, weather, "wind", w, 0.0, 30.0, look.weather.wind) ||
            !read_number(r, weather, "wind_yaw", w, -360.0, 360.0, look.weather.wind_yaw)) {
            return false;
        }
    }
    if (sky) {
        const std::string w = e + "sky_colors.";
        if (!read_colour(r, sky, "top", w, look.sky_colors.top) ||
            !read_colour(r, sky, "horizon", w, look.sky_colors.horizon) ||
            !read_colour(r, sky, "ground", w, look.sky_colors.ground)) {
            return false;
        }
    }
    if (sun) {
        const std::string w = e + "sun.";
        if (!read_number(r, sun, "yaw", w, -360.0, 360.0, look.sun.yaw) ||
            !read_number(r, sun, "elevation", w, 0.0, 90.0, look.sun.elevation) ||
            !read_colour(r, sun, "color", w, look.sun.color) ||
            !read_number(r, sun, "energy", w, 0.0, 16.0, look.sun.energy)) {
            return false;
        }
        if (yyjson_val* sh = yyjson_obj_get(sun, "shadows")) {
            if (!yyjson_is_bool(sh)) return r.fail(ManifestError::InvalidField, w + "shadows must be true or false");
            look.sun.shadows = yyjson_get_bool(sh);
        }
    }
    if (ambient) {
        const std::string w = e + "ambient.";
        if (!read_colour(r, ambient, "color", w, look.ambient.color) ||
            !read_number(r, ambient, "energy", w, 0.0, 16.0, look.ambient.energy)) {
            return false;
        }
    }
    if (fog) {
        const std::string w = e + "fog.";
        if (!read_colour(r, fog, "color", w, look.fog.color) ||
            !read_number(r, fog, "density", w, 0.0, 1.0, look.fog.density)) {
            return false;
        }
    }
    std::string edges;
    if (!r.str(env, "edges", e, edges)) return false;
    look.edges = known(std::move(edges), contract::kEdgeStyles);
    return true;
}

bool read_skybox(Reader& r, yyjson_val* env, Manifest& m) {
    const std::string w = "environment.skybox.";
    yyjson_val* sb = nullptr;
    if (!object_at(r, env, "skybox", "environment.", sb)) return false;
    if (!sb) return true;
    Skybox out;
    std::string s;
    if (!r.str(sb, "preset", w, s)) return false;
    out.preset = known(std::move(s), contract::kSkyPresets);
    s.clear();
    if (!r.str(sb, "horizon", w, s)) return false;
    out.horizon = known(std::move(s), contract::kSkyHorizons);
    s.clear();
    if (!r.str(sb, "skyline", w, s)) return false;
    out.skyline = known(std::move(s), contract::kSkySkylines);
    yyjson_val* clouds = nullptr;
    yyjson_val* time = nullptr;
    if (!object_at(r, sb, "clouds", w, clouds) || !object_at(r, sb, "time", w, time)) return false;
    if (clouds) {
        const std::string c = w + "clouds.";
        if (!read_number(r, clouds, "cover", c, 0.0, 1.0, out.clouds.cover) ||
            !read_number(r, clouds, "speed", c, 0.0, 10.0, out.clouds.speed) ||
            !read_colour(r, clouds, "color", c, out.clouds.color)) {
            return false;
        }
    }
    if (time) {
        const std::string t = w + "time.";
        if (!read_number(r, time, "hour", t, 0.0, 24.0, out.hour) ||
            !read_number(r, time, "cycle_minutes", t, 0.0, 1440.0, out.cycle_minutes)) {
            return false;
        }
    }
    std::string image;
    if (!r.str(sb, "image", w, image)) return false;
    if (!image.empty()) {
        Url u;
        if (!r.asset_url(image, w + "image", u)) return false;
        m.sky = std::move(u);
    }
    if (yyjson_val* faces = yyjson_obj_get(sb, "cubemap")) {
        if (!yyjson_is_arr(faces) || yyjson_arr_size(faces) != 6) {
            return r.fail(ManifestError::InvalidField, w + "cubemap must list six images: +X -X +Y -Y +Z -Z");
        }
        size_t i = 0, max = 0;
        yyjson_val* f = nullptr;
        yyjson_arr_foreach(faces, i, max, f) {
            const std::string field = w + "cubemap[" + std::to_string(i) + "]";
            if (!yyjson_is_str(f) || yyjson_get_len(f) == 0) {
                return r.fail(ManifestError::InvalidField, field + " must be an image address");
            }
            Url u;
            if (!r.asset_url(std::string_view(yyjson_get_str(f), yyjson_get_len(f)), field, u)) return false;
            m.sky_faces.push_back(std::move(u));
        }
        m.sky.reset();  // the faces win over any panorama
    }
    m.skybox = std::move(out);
    return true;
}

bool read_environment(Reader& r, yyjson_val* env, Manifest& m) {
    if (!env) return true;
    if (!yyjson_is_obj(env)) return r.fail(ManifestError::InvalidField, "environment must be an object");
    if (yyjson_val* g = yyjson_obj_get(env, "gravity")) {
        if (!yyjson_is_num(g) || !std::isfinite(yyjson_get_num(g)) || std::fabs(yyjson_get_num(g)) > 1000.0) {
            return r.fail(ManifestError::InvalidField, "environment.gravity must be a number from -1000 to 1000");
        }
        m.gravity = yyjson_get_num(g);
    }
    std::string sky;
    if (!r.str(env, "sky", "environment.", sky)) return false;
    if (!sky.empty()) {
        Url u;
        if (!r.asset_url(sky, "environment.sky", u)) return false;
        m.sky = std::move(u);
    }
    return read_colour(r, env, "accent", "environment.", m.accent) && read_look(r, env, m.look) &&
           read_skybox(r, env, m);
}

bool read_asset_origins(Reader& r, yyjson_val* list, Manifest& m) {
    if (!list) return true;
    if (!yyjson_is_arr(list)) return r.fail(ManifestError::InvalidField, "assetOrigins must be an array");
    if (yyjson_arr_size(list) > 64) return r.fail(ManifestError::InvalidField, "assetOrigins has more than 64 entries");
    size_t i = 0, max = 0;
    yyjson_val* v = nullptr;
    yyjson_arr_foreach(list, i, max, v) {
        const std::string field = "assetOrigins[" + std::to_string(i) + "]";
        if (!yyjson_is_str(v)) return r.fail(ManifestError::InvalidField, field + " must be a string");
        UrlError ue = UrlError::None;
        // Absolute only: an origin is never relative to the manifest.
        auto u = Url::parse({yyjson_get_str(v), yyjson_get_len(v)}, &ue);
        if (!u) return r.fail(ManifestError::InvalidField, field + ": " + to_string(ue));
        m.asset_origins.push_back(u->origin());
    }
    return true;
}

}  // namespace

Manifest::Result Manifest::parse(std::span<const uint8_t> bytes, const Url& manifest_url, Version client) {
    Result res;
    auto fail = [&](ManifestError e, std::string msg) {
        res.error = e;
        res.message = std::move(msg);
        return std::move(res);
    };
    if (bytes.size() > contract::kMaxManifestBytes) {
        return fail(ManifestError::TooLarge,
                    "manifest is larger than " + std::to_string(contract::kMaxManifestBytes) + " bytes");
    }

    yyjson_read_err jerr{};
    // Without YYJSON_READ_INSITU the input is only read, so the cast is safe.
    std::unique_ptr<yyjson_doc, DocDeleter> doc(yyjson_read_opts(
        reinterpret_cast<char*>(const_cast<uint8_t*>(bytes.data())), bytes.size(), YYJSON_READ_NOFLAG, nullptr, &jerr));
    if (!doc) {
        return fail(ManifestError::InvalidJson,
                    std::string(jerr.msg ? jerr.msg : "parse error") + " at byte " + std::to_string(jerr.pos));
    }
    yyjson_val* root = yyjson_doc_get_root(doc.get());
    if (!yyjson_is_obj(root)) return fail(ManifestError::NotAManifest, "manifest must be a JSON object");

    // format first: a manifest from a newer format may not parse as v1.
    yyjson_val* format = yyjson_obj_get(root, "format");
    if (!yyjson_is_str(format)) return fail(ManifestError::NotAManifest, "format is missing");
    const std::string_view fmt{yyjson_get_str(format), yyjson_get_len(format)};
    if (fmt != kManifestFormat) {
        if (fmt.starts_with("webspace/")) {
            return fail(ManifestError::UpdateNeeded,
                        "this client reads webspace/1, the space needs " + std::string(fmt));
        }
        return fail(ManifestError::NotAManifest, "unknown format " + std::string(fmt));
    }

    Manifest m;
    m.url = manifest_url;
    Reader r(m);

    if (yyjson_val* mc = yyjson_obj_get(root, "minClient")) {
        Version need{};
        if (!yyjson_is_str(mc) || !parse_version({yyjson_get_str(mc), yyjson_get_len(mc)}, need)) {
            return fail(ManifestError::InvalidField, "minClient must be a version like \"0.1.0\"");
        }
        if (compare(client, need) < 0) {
            return fail(ManifestError::UpdateNeeded,
                        "the space needs client " + std::string(yyjson_get_str(mc)) + " or newer");
        }
        m.min_client = need;
    }

    yyjson_val* title = yyjson_obj_get(root, "title");
    if (!title) return fail(ManifestError::MissingField, "title is required");
    if (!r.str(root, "title", "", m.title)) return fail(r.error, r.message);
    if (m.title.empty()) return fail(ManifestError::MissingField, "title is required");
    std::string thumbnail;
    bool ok = r.str(root, "description", "", m.description) && r.str(root, "thumbnail", "", thumbnail) &&
              r.str(root, "spawn", "", m.spawn) && read_asset_origins(r, yyjson_obj_get(root, "assetOrigins"), m);
    if (ok && !thumbnail.empty()) {
        Url u;
        ok = r.asset_url(thumbnail, "thumbnail", u);
        if (ok) m.thumbnail = std::move(u);
    }
    if (ok) {
        if (yyjson_val* auth = yyjson_obj_get(root, "auth")) {
            ok = yyjson_is_obj(auth) ? r.str(auth, "mode", "auth.", m.auth_mode)
                                     : r.fail(ManifestError::InvalidField, "auth must be an object");
        }
    }
    ok = ok && read_scene(r, yyjson_obj_get(root, "scene"), m) && read_chunks(r, yyjson_obj_get(root, "chunks"), m) &&
         read_environment(r, yyjson_obj_get(root, "environment"), m) &&
         read_realtime(r, yyjson_obj_get(root, "realtime"), m);
    if (!ok) return fail(r.error, r.message);
    read_logic(yyjson_obj_get(root, "logic"), m);
    read_credits(yyjson_obj_get(root, "credits"), m);

    res.manifest = std::move(m);
    return res;
}

}  // namespace webspace::core
