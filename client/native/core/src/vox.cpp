// MagicaVoxel .vox reading, as tools/gltfgen/voxspace.py read_vox_world and
// server/internal/voxfile read it: every model placed in one grid by the
// scene graph's translations.

#include <algorithm>
#include <charconv>
#include <cstring>
#include <map>
#include <string_view>

#include "webspace/core/canvas.hpp"

namespace webspace::core {

namespace {

constexpr int kVoxMaxSide = 256;
constexpr int64_t kVoxMaxCells = int64_t(1) << 26;
constexpr int kIdentityRotation = 4;

int32_t le32(const uint8_t* p) {
    return int32_t(uint32_t(p[0]) | uint32_t(p[1]) << 8 | uint32_t(p[2]) << 16 | uint32_t(p[3]) << 24);
}

struct Chunk {
    std::string_view id;
    std::span<const uint8_t> body;
    size_t kids = 0, kids_end = 0;
};

bool chunks(std::span<const uint8_t> data, size_t start, size_t end, std::vector<Chunk>& out) {
    out.clear();
    for (size_t i = start; i < end;) {
        if (i + 12 > end) return false;
        const int64_t nc = le32(&data[i + 4]), nk = le32(&data[i + 8]);
        const size_t body = i + 12;
        if (nc < 0 || nk < 0 || int64_t(body) + nc + nk > int64_t(end)) return false;
        Chunk c;
        c.id = std::string_view(reinterpret_cast<const char*>(&data[i]), 4);
        c.body = data.subspan(body, size_t(nc));
        c.kids = body + size_t(nc);
        c.kids_end = c.kids + size_t(nk);
        out.push_back(c);
        i = c.kids_end;
    }
    return true;
}

struct Reader {
    std::span<const uint8_t> b;
    size_t i = 0;
    bool bad = false;

    int32_t num() {
        if (bad || i + 4 > b.size()) {
            bad = true;
            return 0;
        }
        const int32_t v = le32(&b[i]);
        i += 4;
        return v;
    }
    std::string str() {
        const int32_t n = num();
        if (bad || n < 0 || i + size_t(n) > b.size()) {
            bad = true;
            return {};
        }
        std::string s(reinterpret_cast<const char*>(&b[i]), size_t(n));
        i += size_t(n);
        return s;
    }
    std::map<std::string, std::string> dict() {
        std::map<std::string, std::string> out;
        const int32_t n = num();
        if (n < 0 || n > 4096) bad = true;
        for (int k = 0; k < n && !bad; ++k) {
            std::string key = str();
            out[key] = str();
        }
        return out;
    }
};

struct Node {
    char kind = 0;  // 't', 'g', 's'
    std::map<std::string, std::string> attrs;
    int child = 0;
    std::map<std::string, std::string> frame;
    std::vector<int> kids;
};

struct Model {
    std::array<int, 3> size{};
    std::vector<uint8_t> rows;  // x, y, z, colour; empty cells left out
};

struct Placed {
    int model;
    std::array<int, 3> at;
};

bool fail(std::string* error, const char* message) {
    if (error != nullptr) *error = message;
    return false;
}

bool parse_int(std::string_view s, int& out) {
    const auto r = std::from_chars(s.data(), s.data() + s.size(), out);
    return r.ec == std::errc() && r.ptr == s.data() + s.size();
}

// Splits a "_t" value into three whole numbers.
bool parse_translation(const std::string& s, std::array<int, 3>& out) {
    int k = 0;
    size_t i = 0;
    while (i < s.size()) {
        while (i < s.size() && s[i] == ' ') ++i;
        if (i >= s.size()) break;
        size_t j = i;
        while (j < s.size() && s[j] != ' ') ++j;
        if (k >= 3 || !parse_int(std::string_view(s).substr(i, j - i), out[k])) return false;
        ++k;
        i = j;
    }
    return k == 3;
}

}  // namespace

bool read_vox(std::span<const uint8_t> data, VoxWorld& out, std::string* error, bool allow_empty) {
    out = VoxWorld{};
    if (data.size() < 20 || std::memcmp(data.data(), "VOX ", 4) != 0) return fail(error, "not a .vox file");
    const int32_t version = le32(&data[4]);
    if (version != 150 && version != 200) return fail(error, "the .vox version is not 150 or 200");
    std::vector<Chunk> top, kids;
    if (!chunks(data, 8, data.size(), top)) return fail(error, "a chunk runs past the end of the file");
    if (top.empty() || top[0].id != "MAIN") return fail(error, "no MAIN chunk");
    if (!chunks(data, top[0].kids, top[0].kids_end, kids)) return fail(error, "a chunk runs past its parent");

    std::vector<Model> models;
    std::vector<std::array<int, 3>> sizes;
    std::map<int, Node> nodes;
    bool has_palette = false;
    for (const Chunk& c : kids) {
        if (c.id == "SIZE") {
            if (c.body.size() < 12) return fail(error, "SIZE chunk too short");
            std::array<int, 3> s{};
            for (int k = 0; k < 3; ++k) {
                s[k] = le32(&c.body[4 * k]);
                if (s[k] <= 0 || s[k] > kVoxMaxSide) return fail(error, "a model size is outside 1 to 256");
            }
            sizes.push_back(s);
        } else if (c.id == "XYZI") {
            if (models.size() >= sizes.size()) return fail(error, "XYZI without a SIZE before it");
            if (c.body.size() < 4) return fail(error, "XYZI chunk too short");
            const int64_t n = le32(c.body.data());
            if (n < 0 || 4 + 4 * n > int64_t(c.body.size())) return fail(error, "XYZI count runs past the chunk");
            Model m;
            m.size = sizes[models.size()];
            m.rows.reserve(size_t(4 * n));
            for (int64_t i = 0; i < n; ++i) {
                const uint8_t* r = &c.body[size_t(4 + 4 * i)];
                if (r[0] >= m.size[0] || r[1] >= m.size[1] || r[2] >= m.size[2]) {
                    return fail(error, "a cube lies outside its model");
                }
                if (r[3] != 0) m.rows.insert(m.rows.end(), r, r + 4);
            }
            models.push_back(std::move(m));
        } else if (c.id == "RGBA") {
            if (c.body.size() < 1024) return fail(error, "RGBA chunk too short");
            for (int i = 0; i < 256; ++i) std::memcpy(out.palette[i].data(), &c.body[size_t(4 * i)], 4);
            has_palette = true;
        } else if (c.id == "nTRN" || c.id == "nGRP" || c.id == "nSHP") {
            Reader r{c.body};
            const int id = r.num();
            Node nd;
            nd.attrs = r.dict();
            if (c.id == "nTRN") {
                nd.kind = 't';
                nd.child = r.num();
                r.num();  // reserved
                r.num();  // layer
                const int frames = std::clamp(r.num(), 0, 1024);
                for (int f = 0; f < frames && !r.bad; ++f) {
                    auto d = r.dict();
                    if (f == 0) nd.frame = std::move(d);
                }
            } else if (c.id == "nGRP") {
                nd.kind = 'g';
                const int n = std::clamp(r.num(), 0, 65536);
                for (int k = 0; k < n && !r.bad; ++k) nd.kids.push_back(r.num());
            } else {
                nd.kind = 's';
                const int n = std::clamp(r.num(), 0, 1024);
                for (int k = 0; k < n && !r.bad; ++k) {
                    nd.kids.push_back(r.num());
                    r.dict();
                }
            }
            if (r.bad) return fail(error, "a scene-graph chunk ends too early");
            nodes[id] = std::move(nd);
        }
    }
    if (models.empty() && !(allow_empty && has_palette)) return fail(error, "no models in the file");
    if (!has_palette) return fail(error, "the file has no palette (RGBA chunk)");
    if (models.empty()) return true;

    std::vector<Placed> placed;
    if (nodes.empty()) {
        if (models.size() != 1) return fail(error, "several models but no scene graph to place them");
        placed.push_back({0, {0, 0, 0}});
    } else {
        // An explicit stack: a crafted file cannot recurse deeply (depth 64).
        struct Visit {
            int id;
            std::array<int, 3> t;
            int depth;
        };
        std::vector<Visit> stack{{0, {0, 0, 0}, 0}};
        while (!stack.empty()) {
            const Visit v = stack.back();
            stack.pop_back();
            const auto it = nodes.find(v.id);
            if (v.depth > 64 || it == nodes.end()) return fail(error, "the scene graph points at a missing node");
            const Node& nd = it->second;
            if (auto h = nd.attrs.find("_hidden"); h != nd.attrs.end() && h->second == "1") continue;
            if (nd.kind == 't') {
                if (auto r = nd.frame.find("_r"); r != nd.frame.end()) {
                    int rot = 0;
                    if (!parse_int(r->second, rot) || rot != kIdentityRotation) {
                        return fail(error, "a model is rotated or mirrored");
                    }
                }
                std::array<int, 3> d{0, 0, 0};
                if (auto t = nd.frame.find("_t"); t != nd.frame.end() && !parse_translation(t->second, d)) {
                    return fail(error, "a model translation is not three whole numbers");
                }
                stack.push_back({nd.child, {v.t[0] + d[0], v.t[1] + d[1], v.t[2] + d[2]}, v.depth + 1});
            } else if (nd.kind == 'g') {
                // Reversed, so children are visited in file order (later wins).
                for (auto k = nd.kids.rbegin(); k != nd.kids.rend(); ++k) stack.push_back({*k, v.t, v.depth + 1});
            } else {
                for (int m : nd.kids) {
                    if (m < 0 || size_t(m) >= models.size()) return fail(error, "a shape uses a missing model");
                    const auto& s = models[size_t(m)].size;
                    placed.push_back({m, {v.t[0] - s[0] / 2, v.t[1] - s[1] / 2, v.t[2] - s[2] / 2}});
                }
            }
            if (placed.size() > 65536) return fail(error, "too many placed models");
        }
    }
    std::erase_if(placed, [&](const Placed& p) { return models[size_t(p.model)].rows.empty(); });
    if (placed.empty()) return true;
    std::array<int, 3> lo = placed[0].at, hi = placed[0].at;
    for (const Placed& p : placed) {
        for (int k = 0; k < 3; ++k) {
            lo[k] = std::min(lo[k], p.at[k]);
            hi[k] = std::max(hi[k], p.at[k] + models[size_t(p.model)].size[k]);
        }
    }
    const std::array<int, 3> size{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]};
    if (int64_t(size[0]) * size[1] * size[2] > kVoxMaxCells) return fail(error, "the models span too many cubes");
    out.size = size;
    out.corner = lo;
    out.cells.assign(size_t(size[0]) * size[1] * size[2], 0);
    for (const Placed& p : placed) {
        const auto& rows = models[size_t(p.model)].rows;
        for (size_t i = 0; i < rows.size(); i += 4) {
            const int x = rows[i] + p.at[0] - lo[0], y = rows[i + 1] + p.at[1] - lo[1],
                      z = rows[i + 2] + p.at[2] - lo[2];
            out.cells[size_t(x) + size_t(size[0]) * (size_t(y) + size_t(size[1]) * z)] = rows[i + 3];
        }
    }
    return true;
}

}  // namespace webspace::core
