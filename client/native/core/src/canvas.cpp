#include "webspace/core/canvas.hpp"

#include "webspace/core/sha256.hpp"
#include "webspace/proto/contract_generated.h"

#include <algorithm>
#include <cmath>
#include <limits>

namespace webspace::core {

// ---------------------------------------------------------------------------
// Wire codecs (server/internal/logic/canvas.go)

bool decode_canvas_edits(std::span<const uint8_t> packed, std::vector<CanvasEdit>& out, size_t max_edits) {
    out.clear();
    if (packed.size() % contract::kBuildEditBytes != 0 || packed.size() / contract::kBuildEditBytes > max_edits) {
        return false;
    }
    out.reserve(packed.size() / contract::kBuildEditBytes);
    for (size_t i = 0; i < packed.size(); i += contract::kBuildEditBytes) {
        out.push_back({uint16_t(packed[i] | (packed[i + 1] << 8)), packed[i + 2]});
    }
    return true;
}

std::vector<uint8_t> encode_canvas_edits(std::span<const CanvasEdit> edits) {
    std::vector<uint8_t> out;
    out.reserve(edits.size() * contract::kBuildEditBytes);
    for (const CanvasEdit& e : edits) {
        out.push_back(uint8_t(e.index & 0xff));
        out.push_back(uint8_t(e.index >> 8));
        out.push_back(e.colour);
    }
    return out;
}

bool decode_canvas_cells(std::span<const uint8_t> rle, size_t n, std::vector<uint8_t>& out) {
    out.clear();
    if (rle.size() % 2 != 0) return false;
    out.reserve(n);
    for (size_t i = 0; i < rle.size(); i += 2) {
        const size_t run = size_t(rle[i]) + 1;
        if (out.size() + run > n) return false;
        out.insert(out.end(), run, rle[i + 1]);
    }
    return out.size() == n;
}

std::vector<uint8_t> encode_canvas_cells(std::span<const uint8_t> cells) {
    std::vector<uint8_t> out;
    for (size_t i = 0; i < cells.size();) {
        const uint8_t c = cells[i];
        size_t n = 1;
        while (i + n < cells.size() && cells[i + n] == c && n < 256) ++n;
        out.push_back(uint8_t(n - 1));
        out.push_back(c);
        i += n;
    }
    return out;
}

// ---------------------------------------------------------------------------
// VoxelCanvas

bool VoxelCanvas::resize(int sx, int sy, int sz) {
    for (int s : {sx, sy, sz}) {
        if (s < 1 || s > contract::kMaxCanvasSide) return false;
    }
    size_ = {sx, sy, sz};
    cells_.assign(size_t(sx) * sy * sz, 0);
    return true;
}

bool VoxelCanvas::set_cells(std::span<const uint8_t> cells) {
    if (cells.size() != cells_.size()) return false;
    std::copy(cells.begin(), cells.end(), cells_.begin());
    return true;
}

bool VoxelCanvas::set_rle(std::span<const uint8_t> rle) {
    std::vector<uint8_t> cells;
    if (!decode_canvas_cells(rle, cells_.size(), cells)) return false;
    cells_ = std::move(cells);
    return true;
}

void VoxelCanvas::apply(std::span<const CanvasEdit> edits, std::vector<int>* touched) {
    const int sx = size_[0], sz = size_[2];
    for (const CanvasEdit& e : edits) {
        if (e.index >= cells_.size() || cells_[e.index] == e.colour) continue;
        cells_[e.index] = e.colour;
        if (touched == nullptr) continue;
        // A cell's faces and the corner shading of every face within one
        // cell of it (voxmesh's occ() looks one step around a face).
        const int x = e.index % sx, z = (e.index / sx) % sz, y = e.index / (sx * sz);
        const int rx0 = std::max(0, x - 1) / kCanvasBlock, rx1 = std::min(size_[0] - 1, x + 1) / kCanvasBlock;
        const int ry0 = std::max(0, y - 1) / kCanvasBlock, ry1 = std::min(size_[1] - 1, y + 1) / kCanvasBlock;
        const int rz0 = std::max(0, z - 1) / kCanvasBlock, rz1 = std::min(size_[2] - 1, z + 1) / kCanvasBlock;
        for (int ry = ry0; ry <= ry1; ++ry) {
            for (int rz = rz0; rz <= rz1; ++rz) {
                for (int rx = rx0; rx <= rx1; ++rx) {
                    const int id = region_id(rx, ry, rz);
                    if (std::find(touched->begin(), touched->end(), id) == touched->end()) touched->push_back(id);
                }
            }
        }
    }
}

int VoxelCanvas::count() const {
    return int(std::count_if(cells_.begin(), cells_.end(), [](uint8_t c) { return c != 0; }));
}

// ---------------------------------------------------------------------------
// Mesher: a port of tools/gltfgen/voxmesh.py mesh_grid for solid colours
// (every canvas colour is the opaque "voxel" material). The order of the
// steps follows the Python so the two can be read side by side.

namespace {

struct Run {
    int c0, c1;
    int32_t key;
    bool uniform;
};

struct OpenRun {
    int c0, c1;
    int32_t key;
    int first;
};

}  // namespace

CanvasMesh mesh_canvas(const VoxelCanvas& canvas, std::span<const std::array<float, 3>> palette,
                       const CanvasMeshOptions& options) {
    CanvasMesh mesh;
    const std::array<int, 3> size = canvas.size();
    std::array<int, 3> lo{}, hi{};
    for (int k = 0; k < 3; ++k) {
        lo[k] = std::clamp(options.lo[k], 0, size[k]);
        hi[k] = options.hi[k] <= 0 ? size[k] : std::clamp(options.hi[k], lo[k], size[k]);
        if (lo[k] >= hi[k]) return mesh;
    }
    const int chunk = std::max(1, options.chunk);
    const float vs = options.voxel;
    const bool kinds = options.group.size() >= 256;
    const bool some = options.emit.size() >= 256;
    auto opaque = [&](int x, int y, int z) -> int {
        const uint8_t v = canvas.at(x, y, z);
        return v != 0 && (!kinds || options.group[v] == 0) ? 1 : 0;
    };
    // Whether the face of colour v towards neighbour n is hidden.
    auto covered = [&](uint8_t v, uint8_t n) {
        if (n == 0) return false;
        if (!kinds) return true;
        return options.group[n] == 0 || options.group[n] == options.group[v];
    };
    auto colour_of = [&](int c) -> std::array<float, 3> {
        if (palette.size() < 2) return {1.0f, 1.0f, 1.0f};
        return palette[std::min<size_t>(size_t(c), palette.size() - 1)];
    };

    std::vector<int32_t> keys;
    std::vector<uint8_t> uniform;
    std::vector<Run> row;
    std::vector<OpenRun> open, next;

    for (int axis = 0; axis < 3; ++axis) {
        const int b_ax = axis == 0 ? 1 : 0;
        const int c_ax = axis == 2 ? 1 : 2;
        for (int sign : {1, -1}) {
            std::array<int, 3> d{0, 0, 0};
            d[axis] = sign;
            const int S = hi[axis] - lo[axis], B = hi[b_ax] - lo[b_ax], C = hi[c_ax] - lo[c_ax];
            keys.assign(size_t(S) * B * C, -1);
            uniform.assign(keys.size(), 1);
            bool any = false;
            // Keys: colour << 12 | the four corner levels (2 bits each).
            for (int s = 0; s < S; ++s) {
                for (int b = 0; b < B; ++b) {
                    for (int c = 0; c < C; ++c) {
                        std::array<int, 3> p{};
                        p[axis] = lo[axis] + s;
                        p[b_ax] = lo[b_ax] + b;
                        p[c_ax] = lo[c_ax] + c;
                        const uint8_t v = canvas.at(p[0], p[1], p[2]);
                        if (v == 0 || (some && options.emit[v] == 0)) continue;
                        if (covered(v, canvas.at(p[0] + d[0], p[1] + d[1], p[2] + d[2]))) continue;
                        if (options.hide_bottom && axis == 1 && sign < 0 && p[1] == options.bottom) continue;
                        auto occ = [&](int db, int dc) {
                            std::array<int, 3> q{p[0] + d[0], p[1] + d[1], p[2] + d[2]};
                            q[b_ax] += db;
                            q[c_ax] += dc;
                            return opaque(q[0], q[1], q[2]);
                        };
                        int levels[4];
                        static constexpr int kCorners[4][2] = {{-1, -1}, {1, -1}, {1, 1}, {-1, 1}};
                        for (int q = 0; q < 4; ++q) {
                            const int db = kCorners[q][0], dc = kCorners[q][1];
                            const int s1 = occ(db, 0), s2 = occ(0, dc);
                            levels[q] = (s1 && s2) ? 3 : s1 + s2 + occ(db, dc);
                        }
                        const size_t i = (size_t(s) * B + b) * C + c;
                        keys[i] = int32_t(v) << 12 | levels[0] | levels[1] << 2 | levels[2] << 4 | levels[3] << 6;
                        uniform[i] = levels[0] == levels[1] && levels[1] == levels[2] && levels[2] == levels[3];
                        any = true;
                    }
                }
            }
            if (!any) continue;

            const std::array<float, 3> normal{float(d[0]), float(d[1]), float(d[2])};
            // Corners go (b0,c0) (b1,c0) (b1,c1) (b0,c1): counter-clockwise
            // seen from the side e_b x e_c points to; flip for the other side.
            std::array<int, 3> e_b{0, 0, 0}, e_c{0, 0, 0};
            e_b[b_ax] = 1;
            e_c[c_ax] = 1;
            const std::array<int, 3> cross{e_b[1] * e_c[2] - e_b[2] * e_c[1], e_b[2] * e_c[0] - e_b[0] * e_c[2],
                                           e_b[0] * e_c[1] - e_b[1] * e_c[0]};
            const bool flip = cross[0] * d[0] + cross[1] * d[1] + cross[2] * d[2] < 0;
            const int plane_off = sign > 0 ? 1 : 0;

            // b0..c1 in canvas cells (global, as the grain UVs are).
            auto emit = [&](int s, int b0, int b1, int c0, int c1, int32_t k) {
                const int colour = (k >> 12) & 255;
                int levels[4];
                for (int q = 0; q < 4; ++q) levels[q] = (k >> (2 * q)) & 3;
                const std::array<float, 3> rgb = colour_of(colour);
                const uint32_t base = uint32_t(mesh.vertices());
                const int corner[4][2] = {{b0, c0}, {b1, c0}, {b1, c1}, {b0, c1}};
                for (int q = 0; q < 4; ++q) {
                    std::array<int, 3> p{};
                    p[axis] = s + plane_off;
                    p[b_ax] = corner[q][0];
                    p[c_ax] = corner[q][1];
                    for (int a = 0; a < 3; ++a) {
                        mesh.pos.push_back(float(p[a]) * vs);
                        mesh.nrm.push_back(normal[a]);
                        mesh.col.push_back(rgb[a] * kCanvasAo[levels[q]]);
                    }
                    mesh.uv.push_back(float(corner[q][0]) / kCanvasGrain);
                    mesh.uv.push_back(float(corner[q][1]) / kCanvasGrain);
                }
                const uint32_t a0 = base, a1 = base + 1, a2 = base + 2, a3 = base + 3;
                // Split along the diagonal with the closer shading, so the
                // darkening doesn't streak across the quad.
                std::array<uint32_t, 6> tris = levels[0] + levels[2] > levels[1] + levels[3]
                                                   ? std::array<uint32_t, 6>{a1, a2, a3, a1, a3, a0}
                                                   : std::array<uint32_t, 6>{a0, a1, a2, a0, a2, a3};
                if (flip) {
                    std::swap(tris[1], tris[2]);
                    std::swap(tris[4], tris[5]);
                }
                mesh.idx.insert(mesh.idx.end(), tris.begin(), tris.end());
            };

            const bool chunked_b = b_ax != 1, chunked_c = c_ax != 1;
            for (int s = 0; s < S; ++s) {
                const int gs = lo[axis] + s;
                open.clear();
                for (int b = 0; b < B; ++b) {
                    const int gb = lo[b_ax] + b;
                    // A chunk border ends every open rectangle.
                    if (chunked_b && b > 0 && gb % chunk == 0) {
                        for (const OpenRun& o : open) emit(gs, o.first, gb, lo[c_ax] + o.c0, lo[c_ax] + o.c1, o.key);
                        open.clear();
                    }
                    // Runs along c: break on a new key, shading that varies,
                    // or a chunk border.
                    row.clear();
                    const size_t r0 = (size_t(s) * B + b) * C;
                    for (int c = 0; c < C; ++c) {
                        const int32_t k = keys[r0 + c];
                        if (k < 0) continue;
                        const bool brk = c == 0 || k != keys[r0 + c - 1] || !uniform[r0 + c] || !uniform[r0 + c - 1] ||
                                         (chunked_c && (lo[c_ax] + c) % chunk == 0);
                        if (brk) {
                            row.push_back({c, c + 1, k, uniform[r0 + c] != 0});
                        } else {
                            row.back().c1 = c + 1;
                        }
                    }
                    // Merge equal runs of consecutive rows into rectangles.
                    next.clear();
                    for (const Run& run : row) {
                        if (!run.uniform) {
                            emit(gs, gb, gb + 1, lo[c_ax] + run.c0, lo[c_ax] + run.c1, run.key);
                            continue;
                        }
                        int first = gb;
                        for (OpenRun& o : open) {
                            if (o.key == run.key && o.c0 == run.c0 && o.c1 == run.c1) {
                                first = o.first;
                                o.key = -1;  // taken
                                break;
                            }
                        }
                        next.push_back({run.c0, run.c1, run.key, first});
                    }
                    for (const OpenRun& o : open) {
                        if (o.key >= 0) emit(gs, o.first, gb, lo[c_ax] + o.c0, lo[c_ax] + o.c1, o.key);
                    }
                    open.swap(next);
                }
                for (const OpenRun& o : open) {
                    emit(gs, o.first, lo[b_ax] + B, lo[c_ax] + o.c0, lo[c_ax] + o.c1, o.key);
                }
            }
        }
    }
    return mesh;
}

VoxelCanvas coarsen(const VoxelCanvas& canvas, int factor, int min_filled) {
    factor = std::max(1, factor);
    const std::array<int, 3> size = canvas.size();
    VoxelCanvas out;
    if (size[0] == 0) return out;
    out.resize((size[0] + factor - 1) / factor, (size[1] + factor - 1) / factor, (size[2] + factor - 1) / factor);
    std::array<int, 256> votes{};
    for (int y = 0; y < out.size(1); ++y) {
        for (int z = 0; z < out.size(2); ++z) {
            for (int x = 0; x < out.size(0); ++x) {
                int filled = 0;
                votes.fill(0);
                for (int dy = 0; dy < factor; ++dy) {
                    for (int dz = 0; dz < factor; ++dz) {
                        for (int dx = 0; dx < factor; ++dx) {
                            const uint8_t c = canvas.at(x * factor + dx, y * factor + dy, z * factor + dz);
                            if (c == 0) continue;
                            ++filled;
                            ++votes[c];
                        }
                    }
                }
                if (filled < min_filled || filled == 0) continue;
                // The most common colour; the lowest index on a tie.
                const auto best = std::max_element(votes.begin() + 1, votes.end());
                out.set(x, y, z, uint8_t(best - votes.begin()));
            }
        }
    }
    return out;
}

// ---------------------------------------------------------------------------
// Picking: Amanatides and Woo's grid walk, after clipping the ray to the box.

CanvasHit pick_canvas(const VoxelCanvas& canvas, std::array<float, 3> origin, std::array<float, 3> dir,
                      float max_distance) {
    CanvasHit hit;
    const std::array<int, 3> size = canvas.size();
    const float len = std::sqrt(dir[0] * dir[0] + dir[1] * dir[1] + dir[2] * dir[2]);
    if (size[0] == 0 || len <= 0.0f || max_distance <= 0.0f) return hit;
    for (float& v : dir) v /= len;

    // The ray's span inside the box [0, size].
    float t0 = 0.0f, t1 = max_distance;
    int enter_axis = -1;
    for (int k = 0; k < 3; ++k) {
        if (std::fabs(dir[k]) < 1e-9f) {
            if (origin[k] < 0.0f || origin[k] > float(size[k])) return hit;
            continue;
        }
        float a = (0.0f - origin[k]) / dir[k], b = (float(size[k]) - origin[k]) / dir[k];
        if (a > b) std::swap(a, b);
        if (a > t0) {
            t0 = a;
            enter_axis = k;
        }
        t1 = std::min(t1, b);
    }

    auto floor_hit = [&]() {
        // The canvas's floor (y = 0) inside its footprint.
        if (dir[1] >= 0.0f || origin[1] < 0.0f) return;
        const float t = -origin[1] / dir[1];
        if (t > max_distance) return;
        const float x = origin[0] + dir[0] * t, z = origin[2] + dir[2] * t;
        if (x < 0.0f || z < 0.0f || x >= float(size[0]) || z >= float(size[2])) return;
        const int cx = std::min(int(x), size[0] - 1), cz = std::min(int(z), size[2] - 1);
        hit.hit = true;
        hit.floor = true;
        hit.cell = {cx, -1, cz};
        hit.normal = {0, 1, 0};
        hit.place = {cx, 0, cz};
        hit.place_inside = true;
        hit.distance = t;
    };

    if (t0 > t1) {
        floor_hit();
        return hit;
    }
    std::array<float, 3> p{};
    std::array<int, 3> cell{}, step{};
    std::array<float, 3> t_max{}, t_delta{};
    for (int k = 0; k < 3; ++k) {
        p[k] = origin[k] + dir[k] * t0;
        cell[k] = std::clamp(int(std::floor(p[k])), 0, size[k] - 1);
        if (k == enter_axis) {
            // Entering through a face: the first cell is on the far side of it.
            cell[k] = dir[k] > 0 ? 0 : size[k] - 1;
        }
        step[k] = dir[k] > 0 ? 1 : (dir[k] < 0 ? -1 : 0);
        if (step[k] == 0) {
            t_max[k] = std::numeric_limits<float>::infinity();
            t_delta[k] = std::numeric_limits<float>::infinity();
        } else {
            const float edge = float(cell[k] + (step[k] > 0 ? 1 : 0));
            t_max[k] = t0 + (edge - p[k]) / dir[k];
            t_delta[k] = std::fabs(1.0f / dir[k]);
        }
    }
    int last_axis = enter_axis;
    float t = t0;
    while (t <= t1) {
        if (canvas.at(cell[0], cell[1], cell[2]) != 0) {
            hit.hit = true;
            hit.cell = cell;
            hit.distance = t;
            if (last_axis >= 0) hit.normal[last_axis] = -step[last_axis];
            for (int k = 0; k < 3; ++k) hit.place[k] = cell[k] + hit.normal[k];
            hit.place_inside = canvas.inside(hit.place[0], hit.place[1], hit.place[2]);
            return hit;
        }
        int k = 0;
        if (t_max[1] < t_max[k]) k = 1;
        if (t_max[2] < t_max[k]) k = 2;
        t = t_max[k];
        t_max[k] += t_delta[k];
        cell[k] += step[k];
        last_axis = k;
        if (cell[k] < 0 || cell[k] >= size[k]) break;
    }
    floor_hit();
    return hit;
}

bool vox_to_canvas(const VoxWorld& world, VoxelCanvas& out) {
    // The file's z is up and its y points north (-Z in the space).
    const int sx = world.size[0], sy = world.size[2], sz = world.size[1];
    if (!out.resize(sx, sy, sz)) return false;
    for (int y = 0; y < sy; ++y) {
        for (int z = 0; z < sz; ++z) {
            for (int x = 0; x < sx; ++x) {
                const size_t i = size_t(x) + size_t(world.size[0]) * (size_t(sz - 1 - z) + size_t(world.size[1]) * y);
                out.set(x, y, z, world.cells[i]);
            }
        }
    }
    return true;
}

std::vector<int> ghost_diff(const VoxelCanvas& canvas, const VoxelCanvas& blueprint) {
    std::vector<int> out;
    const auto& cells = canvas.cells();
    for (int y = 0; y < canvas.size(1); ++y) {
        for (int z = 0; z < canvas.size(2); ++z) {
            for (int x = 0; x < canvas.size(0); ++x) {
                const int i = canvas.index(x, y, z);
                const uint8_t want = blueprint.at(x, y, z), have = cells[size_t(i)];
                if (want != 0 && have != want) {
                    out.push_back(i * 2);
                } else if (want == 0 && have != 0) {
                    out.push_back(i * 2 + 1);
                }
            }
        }
    }
    return out;
}

std::string canvas_key_id(std::string_view key) {
    const Sha256::Digest sum = Sha256::of(std::span(reinterpret_cast<const uint8_t*>(key.data()), key.size()));
    // RFC 4648 base32, lower case: 12 characters are the first 60 bits.
    static constexpr char kAlphabet[] = "abcdefghijklmnopqrstuvwxyz234567";
    std::string out;
    uint64_t bits = 0;
    for (int i = 0; i < 8; ++i) bits = bits << 8 | sum[size_t(i)];
    for (int i = 0; i < 12; ++i) out.push_back(kAlphabet[(bits >> (59 - 5 * i)) & 31]);
    return out;
}

}  // namespace webspace::core
