// The editor's world: layers of sparse bricks, edit operations, undo
// (core/voxedit.hpp). Files, voxspace.json, meshing and colliders are in
// voxsource.cpp.

#include "webspace/core/voxedit.hpp"

#include <algorithm>
#include <cmath>
#include <cstdlib>

namespace webspace::core {

namespace {

constexpr uint64_t kKeyMask = (uint64_t(1) << 21) - 1;

int local_index(int x, int y, int z) {
    return x + kBrickSide * (z + kBrickSide * y);
}

int local_of(int v) {
    return v - floor_div(v, kBrickSide) * kBrickSide;
}

bool within_limit(const Cell& c) {
    return std::abs(c[0]) < kCellLimit && std::abs(c[1]) < kCellLimit && std::abs(c[2]) < kCellLimit;
}

void order(const Cell& a, const Cell& b, Cell& lo, Cell& hi) {
    for (int k = 0; k < 3; ++k) {
        lo[k] = std::min(a[k], b[k]);
        hi[k] = std::max(a[k], b[k]);
    }
}

int64_t volume(const Cell& lo, const Cell& hi) {
    return int64_t(hi[0] - lo[0] + 1) * int64_t(hi[1] - lo[1] + 1) * int64_t(hi[2] - lo[2] + 1);
}

bool same_cells(const Brick* a, const Brick* b) {
    const bool ea = a == nullptr || a->count == 0, eb = b == nullptr || b->count == 0;
    if (ea || eb) return ea && eb;
    return a->cells == b->cells;
}

std::vector<uint8_t> brick_rle(const Brick* b) {
    static const std::array<uint8_t, kBrickCells> kEmpty{};
    return encode_canvas_cells(b ? std::span<const uint8_t>(b->cells) : std::span<const uint8_t>(kEmpty));
}

}  // namespace

uint64_t brick_key(const Cell& b) {
    return (uint64_t(uint32_t(b[0])) & kKeyMask) << 42 | (uint64_t(uint32_t(b[1])) & kKeyMask) << 21 |
           (uint64_t(uint32_t(b[2])) & kKeyMask);
}

Cell brick_of_key(uint64_t key) {
    auto ext = [](uint64_t v) {
        int x = int(v & kKeyMask);
        if (x & (1 << 20)) x -= 1 << 21;
        return x;
    };
    return {ext(key >> 42), ext(key >> 21), ext(key)};
}

double kit_round(double x) {
    const double v = std::round(x * 1e5) / 1e5;
    return v == 0.0 ? 0.0 : v;
}

// ---------------------------------------------------------------------------
// VoxelLayer

bool VoxelLayer::set_bounds(const std::array<double, 3>& lo, const std::array<double, 3>& hi) {
    if (!(voxel > 0.0)) return false;
    Cell l{}, s{};
    for (int k = 0; k < 3; ++k) {
        const double steps = (lo[k] - origin[k]) / voxel;
        if (std::abs(steps - std::round(steps)) > 1e-6 || std::abs(steps) >= kCellLimit) return false;
        l[k] = int(std::lround(steps));
        const double size = std::round((hi[k] - lo[k]) / voxel);
        if (size < 1 || size >= 2.0 * kCellLimit) return false;
        s[k] = int(size);
    }
    bounds_lo = l;
    bounds_size = s;
    return true;
}

std::array<double, 3> VoxelLayer::bounds_lo_metres() const {
    return {kit_round(origin[0] + voxel * bounds_lo[0]), kit_round(origin[1] + voxel * bounds_lo[1]),
            kit_round(origin[2] + voxel * bounds_lo[2])};
}

std::array<double, 3> VoxelLayer::bounds_hi_metres() const {
    std::array<double, 3> out{};
    for (int k = 0; k < 3; ++k) out[k] = kit_round(origin[k] + voxel * (bounds_lo[k] + bounds_size[k]));
    return out;
}

bool VoxelLayer::fit_bounds() {
    Cell lo{}, hi{};
    if (!extent(lo, hi)) return false;
    bool changed = false;
    for (int k = 0; k < 3; ++k) {
        const int top = std::max(bounds_lo[k] + bounds_size[k], hi[k]);
        const int low = std::min(bounds_lo[k], lo[k]);
        if (low != bounds_lo[k] || top - low != bounds_size[k]) changed = true;
        bounds_lo[k] = low;
        bounds_size[k] = top - low;
    }
    return changed;
}

uint8_t VoxelLayer::at(const Cell& c) const {
    const auto it = bricks_.find(brick_key(brick_of_cell(c)));
    if (it == bricks_.end()) return 0;
    return it->second.cells[size_t(local_index(local_of(c[0]), local_of(c[1]), local_of(c[2])))];
}

uint8_t VoxelLayer::put(const Cell& c, uint8_t colour) {
    const uint64_t key = brick_key(brick_of_cell(c));
    auto it = bricks_.find(key);
    if (it == bricks_.end()) {
        if (colour == 0) return 0;
        it = bricks_.emplace(key, Brick{}).first;
    }
    Brick& b = it->second;
    uint8_t& cell = b.cells[size_t(local_index(local_of(c[0]), local_of(c[1]), local_of(c[2])))];
    const uint8_t old = cell;
    if (old == colour) return old;
    cell = colour;
    const int delta = (colour != 0 ? 1 : 0) - (old != 0 ? 1 : 0);
    b.count += delta;
    count_ += delta;
    if (b.count == 0) bricks_.erase(it);
    return old;
}

bool VoxelLayer::extent(Cell& lo, Cell& hi) const {
    bool any = false;
    for (const auto& [key, b] : bricks_) {
        if (b.count == 0) continue;
        const Cell base = brick_of_key(key);
        Cell blo{kBrickSide, kBrickSide, kBrickSide}, bhi{-1, -1, -1};
        for (int y = 0; y < kBrickSide; ++y) {
            for (int z = 0; z < kBrickSide; ++z) {
                for (int x = 0; x < kBrickSide; ++x) {
                    if (b.cells[size_t(local_index(x, y, z))] == 0) continue;
                    blo = {std::min(blo[0], x), std::min(blo[1], y), std::min(blo[2], z)};
                    bhi = {std::max(bhi[0], x), std::max(bhi[1], y), std::max(bhi[2], z)};
                }
            }
        }
        for (int k = 0; k < 3; ++k) {
            const int l = base[k] * kBrickSide + blo[k], h = base[k] * kBrickSide + bhi[k] + 1;
            lo[k] = any ? std::min(lo[k], l) : l;
            hi[k] = any ? std::max(hi[k], h) : h;
        }
        any = true;
    }
    return any;
}

void VoxelLayer::clear() {
    bricks_.clear();
    count_ = 0;
}

const Brick* VoxelLayer::brick(const Cell& brick) const {
    const auto it = bricks_.find(brick_key(brick));
    return it == bricks_.end() ? nullptr : &it->second;
}

Brick& VoxelLayer::brick_for_write(const Cell& brick) {
    return bricks_[brick_key(brick)];
}

void VoxelLayer::drop_brick_if_empty(const Cell& brick) {
    const auto it = bricks_.find(brick_key(brick));
    if (it != bricks_.end() && it->second.count == 0) bricks_.erase(it);
}

std::array<std::array<float, 3>, 256> VoxelLayer::linear_palette() const {
    auto lin = [](uint8_t c) {
        const double v = c / 255.0;
        return float(v <= 0.04045 ? v / 12.92 : std::pow((v + 0.055) / 1.055, 2.4));
    };
    std::array<std::array<float, 3>, 256> out{};
    for (int i = 1; i < 256; ++i) {
        const auto& p = palette[size_t(i - 1)];
        out[size_t(i)] = {lin(p[0]), lin(p[1]), lin(p[2])};
    }
    return out;
}

// ---------------------------------------------------------------------------
// Stamps

VoxStamp turn_stamp(const VoxStamp& stamp, int turns, bool flip) {
    turns = ((turns % 4) + 4) % 4;
    VoxStamp out = stamp;
    for (int t = 0; t < turns; ++t) {
        // Clockwise seen from above: east goes south. (x, z) -> (sz-1-z, x).
        VoxStamp next;
        next.size = {out.size[2], out.size[1], out.size[0]};
        next.cells.assign(out.cells.size(), 0);
        for (int y = 0; y < out.size[1]; ++y) {
            for (int z = 0; z < out.size[2]; ++z) {
                for (int x = 0; x < out.size[0]; ++x) {
                    const int nx = out.size[2] - 1 - z, nz = x;
                    next.cells[size_t(nx + next.size[0] * (nz + next.size[2] * y))] = out.at(x, y, z);
                }
            }
        }
        out = std::move(next);
    }
    if (flip) {
        for (int y = 0; y < out.size[1]; ++y) {
            for (int z = 0; z < out.size[2]; ++z) {
                uint8_t* row = &out.cells[size_t(out.size[0] * (z + out.size[2] * y))];
                std::reverse(row, row + out.size[0]);
            }
        }
    }
    return out;
}

bool stamp_from_vox(const VoxWorld& world, VoxStamp& out) {
    // The file's z is up and its y points north (-Z in the space).
    const int sx = world.size[0], sy = world.size[2], sz = world.size[1];
    out = {};
    if (sx <= 0 || sy <= 0 || sz <= 0 || sx > kStampMaxSide || sy > kStampMaxSide || sz > kStampMaxSide) return false;
    if (world.cells.size() != size_t(sx) * size_t(sy) * size_t(sz)) return false;
    out.size = {sx, sy, sz};
    out.cells.assign(world.cells.size(), 0);
    bool any = false;
    for (int y = 0; y < sy; ++y) {
        for (int z = 0; z < sz; ++z) {
            for (int x = 0; x < sx; ++x) {
                const uint8_t c = world.cells[size_t(x) + size_t(sx) * (size_t(sz - 1 - z) + size_t(sz) * y)];
                out.cells[size_t(x) + size_t(sx) * (size_t(z) + size_t(sz) * y)] = c;
                any = any || c != 0;
            }
        }
    }
    if (!any) out = {};
    return any;
}

VoxStamp scale_stamp(const VoxStamp& stamp, int up, int down) {
    if (stamp.empty() || up < 1 || down < 1 || (up > 1 && down > 1)) return {};
    if (up == 1 && down == 1) return stamp;
    VoxStamp out;
    Cell n{0, 0, 0};
    int64_t cells = 1;
    for (int a = 0; a < 3; ++a) {
        n[a] = up > 1 ? stamp.size[a] * up : (stamp.size[a] + down - 1) / down;
        if (n[a] > kStampMaxSide) return {};
        cells *= n[a];
    }
    if (cells > kStampMaxCells) return {};
    out.size = n;
    out.cells.assign(size_t(cells), 0);
    if (up > 1) {
        for (int y = 0; y < n[1]; ++y) {
            for (int z = 0; z < n[2]; ++z) {
                for (int x = 0; x < n[0]; ++x) {
                    out.cells[size_t(x + n[0] * (z + n[2] * y))] = stamp.at(x / up, y / up, z / up);
                }
            }
        }
        return out;
    }
    const int need = std::max(1, down * down * down / 4);
    std::array<int, 256> count{};
    for (int y = 0; y < n[1]; ++y) {
        for (int z = 0; z < n[2]; ++z) {
            for (int x = 0; x < n[0]; ++x) {
                count.fill(0);
                int filled = 0;
                for (int dy = 0; dy < down; ++dy) {
                    for (int dz = 0; dz < down; ++dz) {
                        for (int dx = 0; dx < down; ++dx) {
                            const int sx = x * down + dx, sy = y * down + dy, sz = z * down + dz;
                            if (sx >= stamp.size[0] || sy >= stamp.size[1] || sz >= stamp.size[2]) continue;
                            const uint8_t c = stamp.at(sx, sy, sz);
                            if (c == 0) continue;
                            ++count[c];
                            ++filled;
                        }
                    }
                }
                if (filled < need) continue;
                int best = 1;
                for (int c = 2; c < 256; ++c) {
                    if (count[size_t(c)] > count[size_t(best)]) best = c;
                }
                out.cells[size_t(x + n[0] * (z + n[2] * y))] = uint8_t(best);
            }
        }
    }
    return out;
}

void map_stamp(VoxStamp& stamp, const std::array<uint8_t, 256>& map) {
    for (uint8_t& c : stamp.cells) {
        if (c != 0) c = map[c];
    }
}

// ---------------------------------------------------------------------------
// VoxelWorld: writes and history

void VoxelWorld::set_mirror(int axis, int plane2) {
    mirror_axis_ = (axis == 0 || axis == 2) ? axis : -1;
    mirror_plane2_ = plane2;
}

void VoxelWorld::begin_step() {
    if (depth_++ == 0) open_step();
}

void VoxelWorld::end_step() {
    if (depth_ > 0 && --depth_ == 0) close_step();
}

void VoxelWorld::open_step() {
    snapshots_.resize(layers.size());
    for (auto& m : snapshots_) m.clear();
}

bool VoxelWorld::write_one(int layer, const Cell& c, uint8_t colour, EditMode mode) {
    if (!within_limit(c)) return false;
    VoxelLayer& L = layers[size_t(layer)];
    const uint8_t old = L.at(c);
    if (mode == EditMode::Empty && old != 0) return false;
    if (mode == EditMode::Replace && old == 0) return false;
    if (old == colour) return false;
    if (snapshots_.size() < layers.size()) snapshots_.resize(layers.size());
    const Cell b = brick_of_cell(c);
    auto& snaps = snapshots_[size_t(layer)];
    const uint64_t key = brick_key(b);
    if (snaps.find(key) == snaps.end()) {
        const Brick* cur = L.brick(b);
        snaps.emplace(key, cur ? std::make_unique<Brick>(*cur) : nullptr);
    }
    L.put(c, colour);
    ++changed_;
    return true;
}

bool VoxelWorld::write(int layer, const Cell& c, uint8_t colour, EditMode mode) {
    bool any = write_one(layer, c, colour, mode);
    if (mirror_axis_ >= 0) {
        Cell m = c;
        m[size_t(mirror_axis_)] = mirror_plane2_ - 1 - c[size_t(mirror_axis_)];
        if (m != c) any = write_one(layer, m, colour, mode) || any;
    }
    return any;
}

void VoxelWorld::mark_changed(int layer, const Cell& brick, const Brick* before, const Brick* after) {
    if (dirty_.size() < layers.size()) dirty_.resize(layers.size());
    auto& dirty = dirty_[size_t(layer)];
    dirty.insert(brick_key(brick));
    // Which borders the change reaches: bit (dx+1) + 3 (dy+1) + 9 (dz+1).
    uint32_t reach = 0;
    for (int y = 0; y < kBrickSide; ++y) {
        const int dy = y == 0 ? -1 : (y == kBrickSide - 1 ? 1 : 0);
        for (int z = 0; z < kBrickSide; ++z) {
            const int dz = z == 0 ? -1 : (z == kBrickSide - 1 ? 1 : 0);
            for (int x = 0; x < kBrickSide; ++x) {
                const int dx = x == 0 ? -1 : (x == kBrickSide - 1 ? 1 : 0);
                if (dx == 0 && dy == 0 && dz == 0) continue;
                const size_t i = size_t(local_index(x, y, z));
                const uint8_t a = before ? before->cells[i] : 0, b = after ? after->cells[i] : 0;
                if (a == b) continue;
                for (int ox : {0, dx}) {
                    for (int oy : {0, dy}) {
                        for (int oz : {0, dz}) reach |= 1u << ((ox + 1) + 3 * (oy + 1) + 9 * (oz + 1));
                    }
                }
            }
        }
    }
    for (int bit = 0; bit < 27; ++bit) {
        if (bit == 13 || !(reach & (1u << bit))) continue;
        const Cell n{brick[0] + bit % 3 - 1, brick[1] + (bit / 3) % 3 - 1, brick[2] + bit / 9 - 1};
        dirty.insert(brick_key(n));
    }
}

void VoxelWorld::close_step() {
    Step step;
    for (size_t l = 0; l < snapshots_.size() && l < layers.size(); ++l) {
        for (auto& [key, before] : snapshots_[l]) {
            const Cell b = brick_of_key(key);
            const Brick* after = layers[l].brick(b);
            if (same_cells(before.get(), after)) continue;
            mark_changed(int(l), b, before.get(), after);
            Diff d;
            d.layer = int(l);
            d.key = key;
            d.before = brick_rle(before.get());
            d.after = brick_rle(after);
            step.bytes += d.before.size() + d.after.size() + sizeof(Diff);
            step.diffs.push_back(std::move(d));
        }
        snapshots_[l].clear();
    }
    if (step.diffs.empty()) return;
    for (const Step& s : redo_) history_bytes_ -= s.bytes;
    redo_.clear();
    history_bytes_ += step.bytes;
    undo_.push_back(std::move(step));
    while (!undo_.empty() && (int(undo_.size()) > kUndoSteps || history_bytes_ > kUndoBytes)) {
        history_bytes_ -= undo_.front().bytes;
        undo_.pop_front();
    }
}

void VoxelWorld::apply_diff(const Diff& d, bool forward) {
    if (!valid(d.layer)) return;
    VoxelLayer& L = layers[size_t(d.layer)];
    const Cell b = brick_of_key(d.key);
    std::vector<uint8_t> cells;
    if (!decode_canvas_cells(forward ? d.after : d.before, kBrickCells, cells)) return;
    const Brick* cur = L.brick(b);
    const Brick before = cur ? *cur : Brick{};
    int count = 0;
    for (uint8_t c : cells) count += c != 0 ? 1 : 0;
    L.count_ -= before.count;
    if (count == 0) {
        L.bricks_.erase(d.key);
    } else {
        Brick& w = L.brick_for_write(b);
        std::copy(cells.begin(), cells.end(), w.cells.begin());
        w.count = count;
    }
    L.count_ += count;
    mark_changed(d.layer, b, &before, L.brick(b));
}

bool VoxelWorld::undo() {
    if (depth_ > 0 || undo_.empty()) return false;
    Step step = std::move(undo_.back());
    undo_.pop_back();
    for (const Diff& d : step.diffs) apply_diff(d, false);
    redo_.push_back(std::move(step));
    return true;
}

bool VoxelWorld::redo() {
    if (depth_ > 0 || redo_.empty()) return false;
    Step step = std::move(redo_.back());
    redo_.pop_back();
    for (const Diff& d : step.diffs) apply_diff(d, true);
    undo_.push_back(std::move(step));
    return true;
}

void VoxelWorld::clear_history() {
    undo_.clear();
    redo_.clear();
    history_bytes_ = 0;
}

std::vector<BrickRef> VoxelWorld::take_dirty() {
    std::vector<BrickRef> out;
    for (size_t l = 0; l < dirty_.size(); ++l) {
        for (uint64_t key : dirty_[l]) out.push_back({int(l), brick_of_key(key)});
        dirty_[l].clear();
    }
    std::sort(out.begin(), out.end(), [](const BrickRef& a, const BrickRef& b) {
        return a.layer != b.layer ? a.layer < b.layer : a.brick < b.brick;
    });
    return out;
}

void VoxelWorld::mark_layer(int layer) {
    if (!valid(layer)) return;
    if (dirty_.size() < layers.size()) dirty_.resize(layers.size());
    for (const auto& [key, b] : layers[size_t(layer)].bricks()) dirty_[size_t(layer)].insert(key);
}

// ---------------------------------------------------------------------------
// Operations

int64_t VoxelWorld::set(int layer, const Cell& c, uint8_t colour, EditMode mode) {
    if (!valid(layer) || !within_limit(c)) return -1;
    begin_step();
    const int64_t before = changed_;
    write(layer, c, colour, mode);
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

int64_t VoxelWorld::box(int layer, const Cell& a, const Cell& b, uint8_t colour, EditMode mode, bool hollow) {
    Cell lo{}, hi{};
    order(a, b, lo, hi);
    if (!valid(layer) || !within_limit(lo) || !within_limit(hi) || volume(lo, hi) > kEditMaxCells) return -1;
    begin_step();
    const int64_t before = changed_;
    for (int y = lo[1]; y <= hi[1]; ++y) {
        for (int z = lo[2]; z <= hi[2]; ++z) {
            for (int x = lo[0]; x <= hi[0]; ++x) {
                if (hollow && x != lo[0] && x != hi[0] && y != lo[1] && y != hi[1] && z != lo[2] && z != hi[2]) {
                    continue;
                }
                write(layer, {x, y, z}, colour, mode);
            }
        }
    }
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

int64_t VoxelWorld::line(int layer, const Cell& a, const Cell& b, uint8_t colour, EditMode mode) {
    if (!valid(layer) || !within_limit(a) || !within_limit(b)) return -1;
    const int n = std::max({std::abs(b[0] - a[0]), std::abs(b[1] - a[1]), std::abs(b[2] - a[2])});
    if (n > kFillMaxCells) return -1;
    begin_step();
    const int64_t before = changed_;
    for (int i = 0; i <= n; ++i) {
        Cell p{};
        for (int k = 0; k < 3; ++k) {
            // Nearest cube on the segment, halves away from a (symmetric).
            const int64_t num = int64_t(b[k] - a[k]) * i;
            p[k] = a[k] + (n == 0 ? 0 : int(num >= 0 ? (2 * num + n) / (2 * n) : -((-2 * num + n) / (2 * n))));
        }
        write(layer, p, colour, mode);
    }
    const int64_t n_changed = changed_ - before;
    end_step();
    return n_changed;
}

int64_t VoxelWorld::sphere(int layer, const Cell& centre, double radius, uint8_t colour, EditMode mode, bool dome) {
    if (!valid(layer) || !within_limit(centre) || !(radius >= 0.0)) return -1;
    const int r = int(std::floor(radius));
    const Cell lo{centre[0] - r, centre[1] - r, centre[2] - r}, hi{centre[0] + r, centre[1] + r, centre[2] + r};
    if (!within_limit(lo) || !within_limit(hi) || volume(lo, hi) > kEditMaxCells) return -1;
    const double r2 = radius * radius;
    begin_step();
    const int64_t before = changed_;
    for (int dy = dome ? 0 : -r; dy <= r; ++dy) {
        for (int dz = -r; dz <= r; ++dz) {
            for (int dx = -r; dx <= r; ++dx) {
                if (double(dx * dx + dy * dy + dz * dz) > r2) continue;
                write(layer, {centre[0] + dx, centre[1] + dy, centre[2] + dz}, colour, mode);
            }
        }
    }
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

int64_t VoxelWorld::fill(int layer, const Cell& start, int axis, uint8_t colour) {
    if (!valid(layer) || !within_limit(start) || axis < 0 || axis > 2) return -1;
    const VoxelLayer& L = layers[size_t(layer)];
    const uint8_t target = L.at(start);
    if (target == colour) return 0;
    const int u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2;
    auto inside = [&](const Cell& c) {
        if (!within_limit(c)) return false;
        if (target != 0) return true;
        // Air is everywhere: keep to the layer's bounds.
        for (int k = 0; k < 3; ++k) {
            if (c[size_t(k)] < L.bounds_lo[size_t(k)] ||
                c[size_t(k)] >= L.bounds_lo[size_t(k)] + L.bounds_size[size_t(k)]) {
                return false;
            }
        }
        return true;
    };
    if (!inside(start)) return -1;
    std::vector<Cell> todo{start}, area;
    std::unordered_set<uint64_t> seen;
    auto pack = [&](const Cell& c) { return uint64_t(uint32_t(c[size_t(u)])) << 32 | uint32_t(c[size_t(v)]); };
    seen.insert(pack(start));
    while (!todo.empty()) {
        const Cell c = todo.back();
        todo.pop_back();
        area.push_back(c);
        if (int(area.size()) > kFillMaxCells) return -1;
        static constexpr int kSteps[4][2] = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}};
        for (const auto& s : kSteps) {
            Cell n = c;
            n[size_t(u)] += s[0];
            n[size_t(v)] += s[1];
            if (!inside(n) || L.at(n) != target || !seen.insert(pack(n)).second) continue;
            todo.push_back(n);
        }
    }
    begin_step();
    const int64_t before = changed_;
    for (const Cell& c : area) write(layer, c, colour, EditMode::Set);
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

int64_t VoxelWorld::replace(int layer, const Cell& a, const Cell& b, uint8_t from, uint8_t to) {
    Cell lo{}, hi{};
    order(a, b, lo, hi);
    if (!valid(layer) || !within_limit(lo) || !within_limit(hi)) return -1;
    // Recolouring air walks every cell of the box; recolouring cubes walks
    // only the bricks that exist, so a whole layer is cheap.
    if (from == 0 && volume(lo, hi) > kEditMaxCells) return -1;
    if (from == to) return 0;
    const VoxelLayer& L = layers[size_t(layer)];
    begin_step();
    const int64_t before = changed_;
    if (from == 0) {
        for (int y = lo[1]; y <= hi[1]; ++y) {
            for (int z = lo[2]; z <= hi[2]; ++z) {
                for (int x = lo[0]; x <= hi[0]; ++x) {
                    if (L.at({x, y, z}) == 0) write(layer, {x, y, z}, to, EditMode::Set);
                }
            }
        }
    } else {
        std::vector<uint64_t> keys;
        const Cell blo = brick_of_cell(lo), bhi = brick_of_cell(hi);
        for (const auto& [key, brick] : L.bricks()) {
            const Cell bc = brick_of_key(key);
            if (brick.count > 0 && bc[0] >= blo[0] && bc[0] <= bhi[0] && bc[1] >= blo[1] && bc[1] <= bhi[1] &&
                bc[2] >= blo[2] && bc[2] <= bhi[2]) {
                keys.push_back(key);
            }
        }
        std::sort(keys.begin(), keys.end());  // the same undo step whatever the map's order
        for (uint64_t key : keys) {
            const Cell base = brick_of_key(key);
            const Brick* brick = L.brick(base);
            if (brick == nullptr) continue;
            const std::array<uint8_t, kBrickCells> cells = brick->cells;  // write() may change the brick
            for (int i = 0; i < kBrickCells; ++i) {
                if (cells[size_t(i)] != from) continue;
                const Cell c{base[0] * kBrickSide + i % kBrickSide,
                             base[1] * kBrickSide + i / (kBrickSide * kBrickSide),
                             base[2] * kBrickSide + (i / kBrickSide) % kBrickSide};
                if (c[0] < lo[0] || c[0] > hi[0] || c[1] < lo[1] || c[1] > hi[1] || c[2] < lo[2] || c[2] > hi[2]) {
                    continue;
                }
                write(layer, c, to, EditMode::Set);
            }
        }
    }
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

std::array<int64_t, 256> VoxelWorld::colour_counts(int layer) const {
    std::array<int64_t, 256> out{};
    if (!valid(layer)) return out;
    for (const auto& [key, brick] : layers[size_t(layer)].bricks()) {
        if (brick.count == 0) continue;
        for (uint8_t c : brick.cells) ++out[c];
    }
    out[0] = 0;
    return out;
}

int64_t VoxelWorld::extrude(int layer, const Cell& start, const Cell& normal, int distance) {
    if (!valid(layer) || !within_limit(start)) return -1;
    int axis = -1;
    for (int k = 0; k < 3; ++k) {
        if (normal[size_t(k)] != 0) {
            if (axis >= 0 || std::abs(normal[size_t(k)]) != 1) return -1;
            axis = k;
        }
    }
    if (axis < 0 || distance == 0 || std::abs(distance) > kBrickSide * 8) return -1;
    const VoxelLayer& L = layers[size_t(layer)];
    const uint8_t colour = L.at(start);
    auto add = [](const Cell& c, const Cell& d, int t) {
        return Cell{c[0] + d[0] * t, c[1] + d[1] * t, c[2] + d[2] * t};
    };
    auto open_face = [&](const Cell& c) { return L.at(c) == colour && L.at(add(c, normal, 1)) == 0; };
    if (colour == 0 || !open_face(start)) return -1;
    const int u = axis == 0 ? 1 : 0, v = axis == 2 ? 1 : 2;
    std::vector<Cell> todo{start}, face;
    std::unordered_set<uint64_t> seen;
    auto pack = [&](const Cell& c) { return uint64_t(uint32_t(c[size_t(u)])) << 32 | uint32_t(c[size_t(v)]); };
    seen.insert(pack(start));
    while (!todo.empty()) {
        const Cell c = todo.back();
        todo.pop_back();
        face.push_back(c);
        if (int(face.size()) > kFillMaxCells) return -1;
        static constexpr int kSteps[4][2] = {{1, 0}, {-1, 0}, {0, 1}, {0, -1}};
        for (const auto& s : kSteps) {
            Cell n = c;
            n[size_t(u)] += s[0];
            n[size_t(v)] += s[1];
            if (!within_limit(n) || !open_face(n) || !seen.insert(pack(n)).second) continue;
            todo.push_back(n);
        }
    }
    if (int64_t(face.size()) * std::abs(distance) > kEditMaxCells) return -1;
    begin_step();
    const int64_t before = changed_;
    for (const Cell& c : face) {
        if (distance > 0) {
            for (int t = 1; t <= distance; ++t) write(layer, add(c, normal, t), colour, EditMode::Empty);
        } else {
            // Pull in: take cubes of the face's colour off its column.
            for (int t = 0; t < -distance; ++t) {
                const Cell p = add(c, normal, -t);
                if (L.at(p) != colour) break;
                write(layer, p, 0, EditMode::Set);
            }
        }
    }
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

VoxStamp VoxelWorld::copy(int layer, const Cell& a, const Cell& b) const {
    VoxStamp out;
    Cell lo{}, hi{};
    order(a, b, lo, hi);
    if (!valid(layer) || !within_limit(lo) || !within_limit(hi) || volume(lo, hi) > kEditMaxCells) return out;
    const VoxelLayer& L = layers[size_t(layer)];
    out.size = {hi[0] - lo[0] + 1, hi[1] - lo[1] + 1, hi[2] - lo[2] + 1};
    out.cells.assign(size_t(volume(lo, hi)), 0);
    for (int y = 0; y < out.size[1]; ++y) {
        for (int z = 0; z < out.size[2]; ++z) {
            for (int x = 0; x < out.size[0]; ++x) {
                out.cells[size_t(x + out.size[0] * (z + out.size[2] * y))] = L.at({lo[0] + x, lo[1] + y, lo[2] + z});
            }
        }
    }
    return out;
}

int64_t VoxelWorld::paste(int layer, const VoxStamp& stamp, const Cell& at, EditMode mode) {
    if (!valid(layer) || stamp.empty()) return -1;
    if (int64_t(stamp.cells.size()) != int64_t(stamp.size[0]) * stamp.size[1] * stamp.size[2]) return -1;
    const Cell top{at[0] + stamp.size[0] - 1, at[1] + stamp.size[1] - 1, at[2] + stamp.size[2] - 1};
    if (!within_limit(at) || !within_limit(top) || int64_t(stamp.cells.size()) > kEditMaxCells) return -1;
    begin_step();
    const int64_t before = changed_;
    for (int y = 0; y < stamp.size[1]; ++y) {
        for (int z = 0; z < stamp.size[2]; ++z) {
            for (int x = 0; x < stamp.size[0]; ++x) {
                const uint8_t c = stamp.at(x, y, z);
                if (c != 0) write(layer, {at[0] + x, at[1] + y, at[2] + z}, c, mode);
            }
        }
    }
    const int64_t n = changed_ - before;
    end_step();
    return n;
}

int64_t VoxelWorld::move(int layer, const Cell& a, const Cell& b, const Cell& offset, int turns, bool flip) {
    Cell lo{}, hi{};
    order(a, b, lo, hi);
    const VoxStamp s = copy(layer, lo, hi);
    if (s.empty()) return -1;
    const Cell to{lo[0] + offset[0], lo[1] + offset[1], lo[2] + offset[2]};
    const VoxStamp turned = turn_stamp(s, turns, flip);
    const Cell top{to[0] + turned.size[0] - 1, to[1] + turned.size[1] - 1, to[2] + turned.size[2] - 1};
    if (!within_limit(to) || !within_limit(top)) return -1;
    // A selection moves as itself: the mirror stays out of it.
    const int axis = mirror_axis_;
    mirror_axis_ = -1;
    begin_step();
    const int64_t before = changed_;
    box(layer, lo, hi, 0, EditMode::Set);
    paste(layer, turned, to, EditMode::Set);
    const int64_t n = changed_ - before;
    end_step();
    mirror_axis_ = axis;
    return n;
}

}  // namespace webspace::core
