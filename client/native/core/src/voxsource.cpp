// Source files for the editor (core/voxedit.hpp): layer .vox reading and
// writing, voxspace.json as the kit writes it, brick meshes and colliders.
// The writers follow tools/gltfgen/voxspace.py line by line; the Catch2
// round trips compare their bytes with the kit's.

#include <yyjson.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

#include "webspace/core/voxedit.hpp"

namespace webspace::core {

namespace {

// ---------------------------------------------------------------------------
// .vox chunks (voxspace.py _string, _dict, _chunk)

void put32(std::vector<uint8_t>& out, int32_t v) {
    const uint32_t u = uint32_t(v);
    for (int k = 0; k < 4; ++k) out.push_back(uint8_t(u >> (8 * k)));
}

void put_string(std::vector<uint8_t>& out, std::string_view s) {
    put32(out, int32_t(s.size()));
    out.insert(out.end(), s.begin(), s.end());
}

void put_dict(std::vector<uint8_t>& out, std::initializer_list<std::pair<std::string_view, std::string_view>> d) {
    put32(out, int32_t(d.size()));
    for (const auto& [k, v] : d) {
        put_string(out, k);
        put_string(out, v);
    }
}

void put_chunk(std::vector<uint8_t>& out, const char* id, const std::vector<uint8_t>& body,
               const std::vector<uint8_t>& children = {}) {
    out.insert(out.end(), id, id + 4);
    put32(out, int32_t(body.size()));
    put32(out, int32_t(children.size()));
    out.insert(out.end(), body.begin(), body.end());
    out.insert(out.end(), children.begin(), children.end());
}

struct FileCube {
    // Tile (256 a side) and the place within it, in file axes.
    int tx, ty, tz;
    uint8_t x, y, z, colour;
};

}  // namespace

// ---------------------------------------------------------------------------
// Layers <-> .vox

bool load_vox_layer(std::span<const uint8_t> data, VoxelLayer& layer, std::string* error) {
    VoxWorld w;
    if (!read_vox(data, w, error, true)) return false;
    layer.clear();
    layer.palette = w.palette;
    const int sx = w.size[0], sy = w.size[1], sz = w.size[2];
    for (int z = 0; z < sz; ++z) {
        for (int y = 0; y < sy; ++y) {
            const uint8_t* row = &w.cells[size_t(sx) * (size_t(y) + size_t(sy) * size_t(z))];
            for (int x = 0; x < sx; ++x) {
                if (row[x] == 0) continue;
                // File cube (X, Y, Z) is cell (X, Z, -Y - 1).
                const int X = w.corner[0] + x, Y = w.corner[1] + y, Z = w.corner[2] + z;
                const Cell c{X, Z, -Y - 1};
                if (std::abs(c[0]) >= kCellLimit || std::abs(c[1]) >= kCellLimit || std::abs(c[2]) >= kCellLimit) {
                    if (error != nullptr) *error = "cubes lie too far from the layer's origin";
                    layer.clear();
                    return false;
                }
                layer.put(c, row[x]);
            }
        }
    }
    return true;
}

std::vector<uint8_t> write_vox_layer(const VoxelLayer& layer) {
    // voxspace.py grid_to_vox: the grid (bounds) as a file-axes array
    // cubes[X', Y', Z'] with X' = x - lo_x, Y' = (lo_z + size_z - 1) - z,
    // Z' = y - lo_y, whose low corner is world cube corner; then
    // write_vox_world cuts it into 256-cube tiles from that corner.
    const Cell& lo = layer.bounds_lo;
    const Cell& n = layer.bounds_size;
    const Cell corner{lo[0], -lo[2] - n[2], lo[1]};
    std::vector<FileCube> cubes;
    cubes.reserve(size_t(layer.count()));
    for (const auto& [key, b] : layer.bricks()) {
        const Cell base = brick_of_key(key);
        for (int y = 0; y < kBrickSide; ++y) {
            for (int z = 0; z < kBrickSide; ++z) {
                for (int x = 0; x < kBrickSide; ++x) {
                    const uint8_t c = b.cells[size_t(x + kBrickSide * (z + kBrickSide * y))];
                    if (c == 0) continue;
                    const int cx = base[0] * kBrickSide + x, cy = base[1] * kBrickSide + y,
                              cz = base[2] * kBrickSide + z;
                    const int X = cx - lo[0], Y = lo[2] + n[2] - 1 - cz, Z = cy - lo[1];
                    if (X < 0 || Y < 0 || Z < 0 || X >= n[0] || Y >= n[2] || Z >= n[1]) continue;
                    cubes.push_back({X / kVoxModelSide, Y / kVoxModelSide, Z / kVoxModelSide,
                                     uint8_t(X % kVoxModelSide), uint8_t(Y % kVoxModelSide), uint8_t(Z % kVoxModelSide),
                                     c});
                }
            }
        }
    }
    // Tiles in the kit's loop order (x, then y, then z), and in a tile the
    // XYZI order MagicaVoxel writes: z, then y, then x.
    std::sort(cubes.begin(), cubes.end(), [](const FileCube& a, const FileCube& b) {
        if (a.tx != b.tx) return a.tx < b.tx;
        if (a.ty != b.ty) return a.ty < b.ty;
        if (a.tz != b.tz) return a.tz < b.tz;
        if (a.z != b.z) return a.z < b.z;
        if (a.y != b.y) return a.y < b.y;
        return a.x < b.x;
    });

    std::vector<uint8_t> kids;
    std::vector<std::array<int, 3>> places;
    for (size_t i = 0; i < cubes.size();) {
        size_t j = i;
        std::array<int, 3> mn{255, 255, 255}, mx{0, 0, 0};
        while (j < cubes.size() && cubes[j].tx == cubes[i].tx && cubes[j].ty == cubes[i].ty &&
               cubes[j].tz == cubes[i].tz) {
            const std::array<int, 3> p{cubes[j].x, cubes[j].y, cubes[j].z};
            for (int k = 0; k < 3; ++k) {
                mn[k] = std::min(mn[k], p[k]);
                mx[k] = std::max(mx[k], p[k]);
            }
            ++j;
        }
        const std::array<int, 3> tile{cubes[i].tx, cubes[i].ty, cubes[i].tz};
        std::array<int, 3> size{}, low{};
        for (int k = 0; k < 3; ++k) {
            size[k] = mx[k] - mn[k] + 1;
            low[k] = corner[k] + tile[k] * kVoxModelSide + mn[k];
        }
        // MagicaVoxel places a model by its centre, size // 2.
        places.push_back({low[0] + size[0] / 2, low[1] + size[1] / 2, low[2] + size[2] / 2});
        std::vector<uint8_t> body;
        put32(body, size[0]);
        put32(body, size[1]);
        put32(body, size[2]);
        put_chunk(kids, "SIZE", body);
        body.clear();
        put32(body, int32_t(j - i));
        for (size_t q = i; q < j; ++q) {
            body.push_back(uint8_t(cubes[q].x - mn[0]));
            body.push_back(uint8_t(cubes[q].y - mn[1]));
            body.push_back(uint8_t(cubes[q].z - mn[2]));
            body.push_back(cubes[q].colour);
        }
        put_chunk(kids, "XYZI", body);
        i = j;
    }

    // Scene graph: root transform 0 -> group 1 -> (transform, shape) per model.
    std::vector<uint8_t> body;
    put32(body, 0);
    put_dict(body, {});
    for (int v : {1, -1, -1, 1}) put32(body, v);
    put_dict(body, {});
    put_chunk(kids, "nTRN", body);
    body.clear();
    put32(body, 1);
    put_dict(body, {});
    put32(body, int32_t(places.size()));
    for (size_t m = 0; m < places.size(); ++m) put32(body, int32_t(2 + 2 * m));
    put_chunk(kids, "nGRP", body);
    for (size_t m = 0; m < places.size(); ++m) {
        const int node = int(2 + 2 * m);
        const std::string t =
            std::to_string(places[m][0]) + " " + std::to_string(places[m][1]) + " " + std::to_string(places[m][2]);
        body.clear();
        put32(body, node);
        put_dict(body, {});
        for (int v : {node + 1, -1, 0, 1}) put32(body, v);
        put_dict(body, {{"_t", t}});
        put_chunk(kids, "nTRN", body);
        body.clear();
        put32(body, node + 1);
        put_dict(body, {});
        put32(body, 1);
        put32(body, int32_t(m));
        put_dict(body, {});
        put_chunk(kids, "nSHP", body);
    }
    body.clear();
    for (int i = 0; i < 255; ++i) {
        const auto& p = layer.palette[size_t(i)];
        body.insert(body.end(), {p[0], p[1], p[2], 255});
    }
    body.insert(body.end(), {0, 0, 0, 255});
    put_chunk(kids, "RGBA", body);

    std::vector<uint8_t> out{'V', 'O', 'X', ' '};
    put32(out, 150);
    put_chunk(out, "MAIN", {}, kids);
    return out;
}

std::vector<uint8_t> canvas_to_vox(const VoxelCanvas& canvas, std::span<const std::array<uint8_t, 3>> srgb) {
    // A layer of 1 m cubes whose bounds are the canvas from (0, 0, 0):
    // write_vox_layer's file axes are then exactly vox_to_canvas's.
    VoxelLayer layer;
    layer.voxel = 1.0;
    layer.bounds_lo = {0, 0, 0};
    layer.bounds_size = {std::max(canvas.size(0), 1), std::max(canvas.size(1), 1), std::max(canvas.size(2), 1)};
    const size_t colours = std::min<size_t>(srgb.size(), 255);
    for (size_t i = 0; i < colours; ++i) layer.palette[i] = {srgb[i][0], srgb[i][1], srgb[i][2], 255};
    for (int y = 0; y < canvas.size(1); ++y) {
        for (int z = 0; z < canvas.size(2); ++z) {
            for (int x = 0; x < canvas.size(0); ++x) {
                const uint8_t c = canvas.at(x, y, z);
                if (c != 0) layer.put({x, y, z}, c);
            }
        }
    }
    return write_vox_layer(layer);
}

// ---------------------------------------------------------------------------
// voxspace.json (voxspace.py dumps)

const JsonValue* json_get(const JsonValue& map, std::string_view key) {
    if (map.kind != JsonValue::Kind::Map) return nullptr;
    for (size_t i = map.keys.size(); i-- > 0;) {
        if (map.keys[i] == key && i < map.items.size()) return &map.items[i];
    }
    return nullptr;
}

bool layer_from_entry(const JsonValue& entry, VoxelLayer& layer, std::string* error) {
    using K = JsonValue::Kind;
    auto fail = [&](const char* m) {
        if (error != nullptr) *error = m;
        return false;
    };
    auto vec3 = [](const JsonValue* v, std::array<double, 3>& out) {
        if (v == nullptr || v->kind != K::List || v->items.size() != 3) return false;
        for (int k = 0; k < 3; ++k) {
            if (v->items[size_t(k)].kind != K::Number) return false;
            out[size_t(k)] = v->items[size_t(k)].number;
        }
        return true;
    };
    if (entry.kind != K::Map) return fail("a layer must be an object");
    const JsonValue* name = json_get(entry, "name");
    if (name == nullptr || name->kind != K::Text || name->text.empty()) return fail("a layer needs a name");
    const JsonValue* voxel = json_get(entry, "voxel");
    if (voxel == nullptr || voxel->kind != K::Number || !(voxel->number > 0.0))
        return fail("a layer needs a cube size");
    std::array<double, 3> origin{0.0, 0.0, 0.0}, lo{}, hi{};
    if (json_get(entry, "origin") != nullptr && !vec3(json_get(entry, "origin"), origin)) {
        return fail("a layer's origin must be [x, y, z]");
    }
    const JsonValue* bounds = json_get(entry, "bounds");
    if (bounds == nullptr || !vec3(json_get(*bounds, "lo"), lo) || !vec3(json_get(*bounds, "hi"), hi)) {
        return fail("a layer needs bounds {lo, hi}");
    }
    VoxelLayer next = std::move(layer);
    next.name = name->text;
    next.voxel = voxel->number;
    next.origin = origin;
    if (!next.set_bounds(lo, hi)) {
        layer = std::move(next);
        return fail("a layer's bounds are not whole cubes from its origin");
    }
    next.material.fill(VoxMaterial::Voxel);
    if (const JsonValue* mats = json_get(entry, "materials"); mats != nullptr && mats->kind == K::Map) {
        for (size_t i = 0; i < mats->keys.size() && i < mats->items.size(); ++i) {
            const VoxMaterial kind = mats->keys[i] == "water"  ? VoxMaterial::Water
                                     : mats->keys[i] == "glow" ? VoxMaterial::Glow
                                                               : VoxMaterial::Voxel;
            if (mats->items[i].kind != K::List) continue;
            for (const JsonValue& item : mats->items[i].items) {
                const JsonValue* idx = item.kind == K::Map ? json_get(item, "index") : &item;
                if (idx == nullptr || idx->kind != K::Number) continue;
                const double n = idx->number;
                if (n >= 1 && n <= 255) next.material[size_t(n)] = kind;
            }
        }
    }
    const JsonValue* collide = json_get(entry, "collide");
    next.collide = collide == nullptr || collide->kind != K::Text || collide->text != "none";
    layer = std::move(next);
    return true;
}

JsonValue parse_voxspace(std::string_view text) {
    return JsonValue::parse(text, size_t(16) << 20, 64);
}

std::string python_float_repr(double v) {
    if (std::isnan(v)) return "NaN";
    if (std::isinf(v)) return v > 0 ? "Infinity" : "-Infinity";
    // yyjson writes the shortest digits that read back exactly, whatever the
    // C locale; only the layout differs from Python's.
    char buf[64];
    size_t len = 0;
    {
        yyjson_mut_doc* doc = yyjson_mut_doc_new(nullptr);
        yyjson_mut_doc_set_root(doc, yyjson_mut_real(doc, v));
        char* s = yyjson_mut_write(doc, 0, &len);
        len = std::min(len, sizeof(buf) - 1);
        if (s != nullptr) std::memcpy(buf, s, len);
        free(s);
        yyjson_mut_doc_free(doc);
    }
    std::string_view s(buf, len);
    const bool neg = !s.empty() && s[0] == '-';
    if (neg) s.remove_prefix(1);
    int exp10 = 0;
    const size_t e = s.find_first_of("eE");
    if (e != std::string_view::npos) {
        std::string_view ex = s.substr(e + 1);
        bool eneg = false;
        if (!ex.empty() && (ex[0] == '-' || ex[0] == '+')) {
            eneg = ex[0] == '-';
            ex.remove_prefix(1);
        }
        for (char c : ex) exp10 = exp10 * 10 + (c - '0');
        if (eneg) exp10 = -exp10;
        s = s.substr(0, e);
    }
    const size_t dot = s.find('.');
    const std::string_view whole = s.substr(0, dot);
    const std::string_view frac = dot == std::string_view::npos ? std::string_view{} : s.substr(dot + 1);
    // value = 0.digits * 10^point
    std::string digits = std::string(whole) + std::string(frac);
    int point = int(whole.size()) + exp10;
    while (digits.size() > 1 && digits[0] == '0') {
        digits.erase(0, 1);
        --point;
    }
    while (digits.size() > 1 && digits.back() == '0') digits.pop_back();
    std::string out = neg ? "-" : "";
    if (digits == "0") return out + "0.0";
    const int exp = point - 1;
    if (exp >= -4 && exp < 16) {
        if (point <= 0) {
            out += "0." + std::string(size_t(-point), '0') + digits;
        } else if (size_t(point) >= digits.size()) {
            out += digits + std::string(size_t(point) - digits.size(), '0') + ".0";
        } else {
            out += digits.substr(0, size_t(point)) + "." + digits.substr(size_t(point));
        }
        return out;
    }
    out += digits.substr(0, 1);
    if (digits.size() > 1) out += "." + digits.substr(1);
    const int a = std::abs(exp);
    out += exp < 0 ? "e-" : "e+";
    if (a < 10) out += "0";
    out += std::to_string(a);
    return out;
}

namespace {

void quote(std::string& out, std::string_view s) {
    static const char* kHex = "0123456789abcdef";
    out += '"';
    for (const char ch : s) {
        const auto c = static_cast<unsigned char>(ch);
        switch (c) {
            case '"':
                out += "\\\"";
                break;
            case '\\':
                out += "\\\\";
                break;
            case '\b':
                out += "\\b";
                break;
            case '\f':
                out += "\\f";
                break;
            case '\n':
                out += "\\n";
                break;
            case '\r':
                out += "\\r";
                break;
            case '\t':
                out += "\\t";
                break;
            default:
                if (c < 0x20) {
                    out += "\\u00";
                    out += kHex[c >> 4];
                    out += kHex[c & 15];
                } else {
                    out += ch;  // ensure_ascii=False: UTF-8 as it is
                }
        }
    }
    out += '"';
}

void dump(const JsonValue& v, int indent, std::string& out) {
    using K = JsonValue::Kind;
    switch (v.kind) {
        case K::Null:
            out += "null";
            return;
        case K::Bool:
            out += v.boolean ? "true" : "false";
            return;
        case K::Number:
            out += v.integer ? std::to_string(v.whole) : python_float_repr(v.number);
            return;
        case K::Text:
            quote(out, v.text);
            return;
        case K::List:
        case K::Map: {
            const bool map = v.kind == K::Map;
            if (v.items.empty()) {
                out += map ? "{}" : "[]";
                return;
            }
            out += map ? "{\n" : "[\n";
            const std::string pad(size_t(indent + 2), ' ');
            for (size_t i = 0; i < v.items.size(); ++i) {
                if (i > 0) out += ",\n";
                out += pad;
                if (map) {
                    quote(out, i < v.keys.size() ? std::string_view(v.keys[i]) : std::string_view{});
                    out += ": ";
                }
                dump(v.items[i], indent + 2, out);
            }
            out += '\n';
            out.append(size_t(indent), ' ');
            out += map ? '}' : ']';
            return;
        }
    }
}

bool is_space(char c) {
    return c == ' ' || c == '\n' || c == '\t' || c == '\r' || c == '\f' || c == '\v';
}

bool is_num(char c) {
    return (c >= '0' && c <= '9') || c == '.' || c == 'e' || c == '+' || c == '-';
}

// re.sub(r"\[\s+(-?[\d.e+-]+(?:,\s+-?[\d.e+-]+)*)\s+\]", "[a, b]", text):
// tokens hold no spaces or commas, so the match never backtracks.
std::string collapse_number_lists(const std::string& t) {
    std::string out;
    out.reserve(t.size());
    const size_t n = t.size();
    size_t i = 0;
    std::vector<std::string_view> tokens;
    while (i < n) {
        if (t[i] == '[') {
            size_t j = i + 1;
            while (j < n && is_space(t[j])) ++j;
            bool ok = j > i + 1;
            tokens.clear();
            size_t end = 0;
            while (ok) {
                const size_t start = j;
                while (j < n && is_num(t[j])) ++j;
                if (j == start) {
                    ok = false;
                    break;
                }
                tokens.emplace_back(t.data() + start, j - start);
                if (j < n && t[j] == ',') {
                    size_t m = j + 1;
                    while (m < n && is_space(t[m])) ++m;
                    if (m > j + 1 && m < n && is_num(t[m])) {
                        j = m;
                        continue;
                    }
                    ok = false;  // "," must be followed by spaces and a number
                    break;
                }
                size_t m = j;
                while (m < n && is_space(t[m])) ++m;
                ok = m > j && m < n && t[m] == ']';
                end = m;
                break;
            }
            if (ok) {
                out += '[';
                for (size_t k = 0; k < tokens.size(); ++k) {
                    if (k > 0) out += ", ";
                    out += tokens[k];
                }
                out += ']';
                i = end + 1;
                continue;
            }
        }
        out += t[i++];
    }
    return out;
}

}  // namespace

std::string dump_voxspace(const JsonValue& doc) {
    std::string text;
    dump(doc, 0, text);
    return collapse_number_lists(text) + "\n";
}

// ---------------------------------------------------------------------------
// Brick meshes

BrickPatch brick_patch(const VoxelLayer& layer, const Cell& brick, int factor) {
    BrickPatch p;
    p.factor = factor == 2 ? 2 : 1;
    p.brick = brick;
    constexpr int kSide = kBrickSide + 2;
    p.cells.resize(kSide, kSide, kSide);
    const Cell base{brick[0] * kBrickSide - 1, brick[1] * kBrickSide - 1, brick[2] * kBrickSide - 1};
    if (p.factor == 1) {
        // The 27 bricks around, looked up once.
        std::array<const Brick*, 27> near{};
        for (int i = 0; i < 27; ++i)
            near[size_t(i)] = layer.brick({brick[0] + i % 3 - 1, brick[1] + (i / 3) % 3 - 1, brick[2] + i / 9 - 1});
        const Brick* own = near[13];
        p.empty = own == nullptr || own->count == 0;
        if (p.empty) return p;
        auto split = [](int q, int& which, int& local) {
            const int l = q - 1;
            which = l < 0 ? 0 : (l >= kBrickSide ? 2 : 1);
            local = l - (which - 1) * kBrickSide;
        };
        for (int y = 0; y < kSide; ++y) {
            int wy, ly;
            split(y, wy, ly);
            for (int z = 0; z < kSide; ++z) {
                int wz, lz;
                split(z, wz, lz);
                for (int x = 0; x < kSide; ++x) {
                    int wx, lx;
                    split(x, wx, lx);
                    const Brick* b = near[size_t(wx + 3 * wy + 9 * wz)];
                    if (b != nullptr) p.cells.set(x, y, z, b->cells[size_t(lx + kBrickSide * (lz + kBrickSide * ly))]);
                }
            }
        }
        const int row = layer.bounds_lo[1] - base[1];
        p.bottom = row >= 1 && row <= kBrickSide ? row : -1;
        return p;
    }
    // 2x coarse: a coarse cell is filled when at least half its 8 cells
    // are, with their most common colour (ties to the lower number).
    bool any = false;
    for (int y = 0; y < kSide; ++y) {
        for (int z = 0; z < kSide; ++z) {
            for (int x = 0; x < kSide; ++x) {
                const Cell cc{base[0] + x, base[1] + y, base[2] + z};
                uint8_t seen[8];
                int filled = 0;
                for (int q = 0; q < 8; ++q) {
                    const uint8_t c = layer.at({2 * cc[0] + (q & 1), 2 * cc[1] + ((q >> 1) & 1), 2 * cc[2] + (q >> 2)});
                    if (c != 0) seen[filled++] = c;
                }
                if (filled < 4) continue;
                std::sort(seen, seen + filled);
                uint8_t best = seen[0];
                int best_n = 0;
                for (int a = 0; a < filled;) {
                    int b = a;
                    while (b < filled && seen[b] == seen[a]) ++b;
                    if (b - a > best_n) {
                        best_n = b - a;
                        best = seen[a];
                    }
                    a = b;
                }
                p.cells.set(x, y, z, best);
                if (x >= 1 && x <= kBrickSide && y >= 1 && y <= kBrickSide && z >= 1 && z <= kBrickSide) any = true;
            }
        }
    }
    p.empty = !any;
    const int row = floor_div(layer.bounds_lo[1], 2) - base[1];
    p.bottom = row >= 1 && row <= kBrickSide ? row : -1;
    return p;
}

BrickMeshes mesh_patch(const BrickPatch& patch, const std::array<std::array<float, 3>, 256>& linear,
                       const std::array<VoxMaterial, 256>& material, double voxel) {
    BrickMeshes out;
    if (patch.empty) return out;
    std::array<uint8_t, 256> group{}, emit_solid{}, emit_glow{}, emit_water{};
    for (int c = 1; c < 256; ++c) {
        const VoxMaterial m = material[size_t(c)];
        group[size_t(c)] = m == VoxMaterial::Water ? 1 : 0;
        emit_solid[size_t(c)] = m == VoxMaterial::Voxel;
        emit_glow[size_t(c)] = m == VoxMaterial::Glow;
        emit_water[size_t(c)] = m == VoxMaterial::Water;
    }
    // Which kinds the brick itself holds.
    bool has[3] = {false, false, false};
    for (int y = 1; y <= kBrickSide; ++y) {
        for (int z = 1; z <= kBrickSide; ++z) {
            for (int x = 1; x <= kBrickSide; ++x) {
                const uint8_t c = patch.cells.at(x, y, z);
                if (c != 0) has[int(material[c])] = true;
            }
        }
    }
    const float vs = float(voxel * patch.factor);
    CanvasMeshOptions o;
    o.voxel = vs;
    o.lo = {1, 1, 1};
    o.hi = {kBrickSide + 1, kBrickSide + 1, kBrickSide + 1};
    o.chunk = 1 << 20;  // the brick is the only split
    o.hide_bottom = patch.bottom >= 0;
    o.bottom = patch.bottom;
    o.group = group;
    const std::span<const std::array<float, 3>> pal(linear);
    auto run = [&](const std::array<uint8_t, 256>& emit, CanvasMesh& mesh) {
        o.emit = emit;
        mesh = mesh_canvas(patch.cells, pal, o);
        for (float& v : mesh.pos) v -= vs;  // from the brick's low corner
    };
    if (has[int(VoxMaterial::Voxel)]) run(emit_solid, out.solid);
    if (has[int(VoxMaterial::Glow)]) run(emit_glow, out.glow);
    if (has[int(VoxMaterial::Water)]) run(emit_water, out.water);
    return out;
}

// ---------------------------------------------------------------------------
// Picking

VoxelHit pick_layer(const VoxelLayer& layer, const std::array<double, 3>& origin, const std::array<double, 3>& dir,
                    double max_metres) {
    VoxelHit hit;
    const double len = std::sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2]);
    if (len <= 0.0 || !(max_metres > 0.0) || !(layer.voxel > 0.0) || layer.count() == 0) return hit;
    // In cube units from the layer's origin.
    std::array<double, 3> o{}, d{};
    for (int k = 0; k < 3; ++k) {
        o[size_t(k)] = (origin[size_t(k)] - layer.origin[size_t(k)]) / layer.voxel;
        d[size_t(k)] = dir[size_t(k)] / len;
    }
    const double max_t = max_metres / layer.voxel;
    Cell cell{}, step{};
    std::array<double, 3> t_max{}, t_delta{};
    for (int k = 0; k < 3; ++k) {
        const size_t i = size_t(k);
        if (std::abs(o[i]) >= kCellLimit) return hit;
        cell[i] = int(std::floor(o[i]));
        step[i] = d[i] > 0 ? 1 : (d[i] < 0 ? -1 : 0);
        if (step[i] == 0) {
            t_max[i] = t_delta[i] = 1e300;
        } else {
            const double next = d[i] > 0 ? std::floor(o[i]) + 1.0 : std::floor(o[i]);
            t_max[i] = (next - o[i]) / d[i];
            t_delta[i] = 1.0 / std::abs(d[i]);
        }
    }
    Cell normal{0, 0, 0};
    double t = 0.0;
    const Brick* brick = nullptr;
    uint64_t brick_at = ~uint64_t(0);
    while (t <= max_t) {
        const uint64_t key = brick_key(brick_of_cell(cell));
        if (key != brick_at) {
            brick_at = key;
            brick = layer.brick(brick_of_cell(cell));
        }
        if (brick != nullptr) {
            const Cell l{cell[0] - floor_div(cell[0], kBrickSide) * kBrickSide,
                         cell[1] - floor_div(cell[1], kBrickSide) * kBrickSide,
                         cell[2] - floor_div(cell[2], kBrickSide) * kBrickSide};
            if (brick->cells[size_t(l[0] + kBrickSide * (l[2] + kBrickSide * l[1]))] != 0) {
                hit.hit = true;
                hit.cell = cell;
                hit.normal = normal;
                hit.distance = t * layer.voxel;
                return hit;
            }
        }
        const int k = t_max[0] < t_max[1] ? (t_max[0] < t_max[2] ? 0 : 2) : (t_max[1] < t_max[2] ? 1 : 2);
        const size_t i = size_t(k);
        t = t_max[i];
        t_max[i] += t_delta[i];
        cell[i] += step[i];
        if (std::abs(cell[i]) >= kCellLimit) break;
        normal = {0, 0, 0};
        normal[i] = -step[i];
    }
    return hit;
}

// ---------------------------------------------------------------------------
// Colliders (voxspace.py auto_boxes)

std::vector<std::pair<Cell, Cell>> layer_auto_boxes(const VoxelLayer& layer) {
    std::vector<std::pair<Cell, Cell>> boxes;
    Cell lo{}, hi{};
    if (!layer.extent(lo, hi)) return boxes;
    const int nx = hi[0] - lo[0], ny = hi[1] - lo[1], nz = hi[2] - lo[2];
    if (int64_t(nx) * ny * nz > (int64_t(1) << 28)) return boxes;
    // occ[(i * ny + j) * nz + k]: the kit walks np.argwhere's order.
    std::vector<uint8_t> occ(size_t(nx) * size_t(ny) * size_t(nz), 0);
    auto at = [&](int i, int j, int k) -> uint8_t& {
        return occ[(size_t(i) * size_t(ny) + size_t(j)) * size_t(nz) + size_t(k)];
    };
    for (const auto& [key, b] : layer.bricks()) {
        const Cell base = brick_of_key(key);
        for (int y = 0; y < kBrickSide; ++y) {
            for (int z = 0; z < kBrickSide; ++z) {
                for (int x = 0; x < kBrickSide; ++x) {
                    const uint8_t c = b.cells[size_t(x + kBrickSide * (z + kBrickSide * y))];
                    if (c == 0 || layer.material[c] == VoxMaterial::Water) continue;
                    at(base[0] * kBrickSide + x - lo[0], base[1] * kBrickSide + y - lo[1],
                       base[2] * kBrickSide + z - lo[2]) = 1;
                }
            }
        }
    }
    for (int i = 0; i < nx; ++i) {
        for (int j = 0; j < ny; ++j) {
            for (int k = 0; k < nz; ++k) {
                if (!at(i, j, k)) continue;
                int i2 = i + 1;
                while (i2 < nx && at(i2, j, k)) ++i2;
                int k2 = k + 1;
                for (; k2 < nz; ++k2) {
                    bool all = true;
                    for (int a = i; a < i2 && all; ++a) all = at(a, j, k2) != 0;
                    if (!all) break;
                }
                int j2 = j + 1;
                for (; j2 < ny; ++j2) {
                    bool all = true;
                    for (int a = i; a < i2 && all; ++a) {
                        for (int c = k; c < k2 && all; ++c) all = at(a, j2, c) != 0;
                    }
                    if (!all) break;
                }
                for (int a = i; a < i2; ++a) {
                    for (int b = j; b < j2; ++b) {
                        for (int c = k; c < k2; ++c) at(a, b, c) = 0;
                    }
                }
                boxes.push_back({{lo[0] + i, lo[1] + j, lo[2] + k}, {lo[0] + i2, lo[1] + j2, lo[2] + k2}});
            }
        }
    }
    return boxes;
}

}  // namespace webspace::core
