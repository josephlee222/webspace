#pragma once
// The in-app editor's world (0.4.0 M23-A, docs/creating.md): a voxel space
// source held as layers of sparse 16-cube bricks that edits change, undo
// rewinds and the editor meshes brick by brick.
//
// - VoxelLayer: one voxspace.json layer (cube size, origin, bounds, its
//   255-colour palette and material kinds) and its cubes, kept as bricks
//   of 16 x 16 x 16 cells that exist only where there are cubes.
// - VoxelWorld: the layers plus the edit operations (place, box, line,
//   sphere, flood fill, replace, extrude, copy and paste with quarter
//   turns, move), an optional mirror, undo and redo (each step a compact
//   diff of the bricks it changed: 200 steps, 64 MB), and the bricks each
//   change leaves to remesh.
// - Saving is lossless: write_vox_layer() writes the bytes the voxel kit's
//   grid_to_vox writes for the same cubes (tools/gltfgen/voxspace.py), and
//   dump_voxspace() writes voxspace.json as voxspace.dumps does, so a
//   source the kit saved and the editor saves again stays byte for byte.
// - brick_patch() copies a brick and its border (cheap, under the caller's
//   lock); mesh_patch() then meshes it with the canvas mesher on a worker.
// - layer_auto_boxes() is the kit's auto_boxes (colliders for Walk here).
//
// Cells are whole cubes counted from the layer's origin in space axes
// (x east, y up, z south): cube (x, y, z) has its low corner at
// origin + voxel * (x, y, z). Not thread-safe: one owner (the binding
// holds a mutex).

#include <array>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "webspace/core/canvas.hpp"
#include "webspace/core/logic.hpp"

namespace webspace::core {

inline constexpr int kBrickSide = 16;
inline constexpr int kBrickCells = kBrickSide * kBrickSide * kBrickSide;
inline constexpr int kUndoSteps = 200;
inline constexpr size_t kUndoBytes = size_t(64) << 20;
// One operation changes at most this many cells (a 160-cube box); bigger
// edits are refused rather than freezing the app.
inline constexpr int64_t kEditMaxCells = int64_t(1) << 22;
// Flood fill and extrude walk at most this many cells.
inline constexpr int kFillMaxCells = 1 << 16;
// Cells stay within this many cubes of the origin on every axis.
inline constexpr int kCellLimit = 1 << 19;
inline constexpr int kVoxModelSide = 256;  // the .vox format's model limit

using Cell = std::array<int, 3>;

// voxel.py MATERIALS: how a colour draws and collides.
enum class VoxMaterial : uint8_t { Voxel = 0, Water = 1, Glow = 2 };

struct Brick {
    std::array<uint8_t, kBrickCells> cells{};  // x + 16 * (z + 16 * y)
    int count = 0;                             // filled cells
};

class VoxelLayer {
public:
    std::string name;
    double voxel = 0.25;
    std::array<double, 3> origin{0.0, 0.0, 0.0};
    // voxspace.json bounds in whole cubes from the origin: low corner and
    // size. The kit cuts .vox models from the bounds' low corner, so the
    // writer needs them; fit_bounds() grows them around new cubes.
    Cell bounds_lo{0, 0, 0};
    Cell bounds_size{1, 1, 1};
    // palette[i - 1] is colour i's RGBA as the .vox file keeps it.
    std::array<std::array<uint8_t, 4>, 256> palette{};
    std::array<VoxMaterial, 256> material{};  // by colour number
    bool collide = true;                      // "auto" (else "none")

    // Bounds from voxspace.json metres; false when they are not a whole
    // number of cubes from the origin (the kit refuses those too).
    bool set_bounds(const std::array<double, 3>& lo, const std::array<double, 3>& hi);
    // Bounds in metres as the kit writes them (r(): 5 decimals, no -0.0).
    std::array<double, 3> bounds_lo_metres() const;
    std::array<double, 3> bounds_hi_metres() const;
    // Grows the bounds to hold every cube (never shrinks them); true when
    // they changed, so voxspace.json needs the new numbers.
    bool fit_bounds();

    uint8_t at(const Cell& c) const;
    // Sets one cell without history (loading, undo); returns the old colour.
    uint8_t put(const Cell& c, uint8_t colour);
    int64_t count() const { return count_; }
    // The smallest box holding every cube, [lo, hi); false when empty.
    bool extent(Cell& lo, Cell& hi) const;
    void clear();

    // Bricks by key (see brick_key()).
    const std::unordered_map<uint64_t, Brick>& bricks() const { return bricks_; }
    const Brick* brick(const Cell& brick) const;
    Brick& brick_for_write(const Cell& brick);
    void drop_brick_if_empty(const Cell& brick);
    // Bytes the bricks use (memory meters).
    size_t memory() const { return bricks_.size() * sizeof(Brick); }

    // Linear RGB per colour (sRGB palette decoded), entry 0 unused: what
    // mesh_patch() takes.
    std::array<std::array<float, 3>, 256> linear_palette() const;

private:
    friend class VoxelWorld;
    std::unordered_map<uint64_t, Brick> bricks_;
    int64_t count_ = 0;
};

uint64_t brick_key(const Cell& brick);
Cell brick_of_key(uint64_t key);
inline int floor_div(int a, int b) {
    return a >= 0 ? a / b : -((-a + b - 1) / b);
}
inline Cell brick_of_cell(const Cell& c) {
    return {floor_div(c[0], kBrickSide), floor_div(c[1], kBrickSide), floor_div(c[2], kBrickSide)};
}

// Kit rounding: round(x, 5) with no -0.0 (gltfgen.r).
double kit_round(double x);

// .vox files ---------------------------------------------------------------

// Reads a layer's .vox (as voxspace.py vox_to_grid places it: file cube
// (X, Y, Z) is cell (X, Z, -Y - 1)) into `layer`, replacing its cubes and
// palette; voxel, origin and bounds must be set first. An empty file (no
// models) is an empty layer.
bool load_vox_layer(std::span<const uint8_t> data, VoxelLayer& layer, std::string* error = nullptr);

// The layer's .vox, byte-equal to voxspace.py grid_to_vox for the same
// cubes and bounds: models of at most 256 a side cut from the bounds' low
// corner, palette entries 1-255 with alpha 255. Cubes outside the bounds
// are left out, so call fit_bounds() first.
std::vector<uint8_t> write_vox_layer(const VoxelLayer& layer);

// A build canvas as a .vox file (0.4.0 M25.3, the build view's "Save as a
// .vox file"): the inverse of vox_to_canvas (file z up, file y along the
// canvas's -z), written like a layer, so MagicaVoxel and the editor read
// it. `srgb` is the canvas's palette, colour 1 first; the rest of the
// file's 255 colours are black.
std::vector<uint8_t> canvas_to_vox(const VoxelCanvas& canvas, std::span<const std::array<uint8_t, 3>> srgb);

// voxspace.json --------------------------------------------------------------

// A map's value by key (the last one, as Python keeps); null when missing.
const JsonValue* json_get(const JsonValue& map, std::string_view key);
// A voxspace.json layer entry's settings into `layer`: name, voxel,
// origin (default 0), bounds, materials (glow and water colour numbers,
// bare or {"index": n, ...}) and collide. Cubes and palette stay.
bool layer_from_entry(const JsonValue& entry, VoxelLayer& layer, std::string* error = nullptr);

// Parses a source document keeping key order and int versus float; Null
// for anything malformed (a source may be up to 16 MB).
JsonValue parse_voxspace(std::string_view text);
// The text voxspace.dumps writes: json.dumps(indent=2, ensure_ascii=False)
// with Python's float repr, short number lists on one line, and a final
// newline.
std::string dump_voxspace(const JsonValue& doc);
// Python's repr() of a float ("1.0", "1e-05", "1.5e+16").
std::string python_float_repr(double v);

// Editing --------------------------------------------------------------------

// How a shape writes, as the kit's brushes: Set overwrites, Empty fills
// only air, Replace recolours only cubes already there (paint).
enum class EditMode : uint8_t { Set = 0, Empty = 1, Replace = 2 };

// Cubes copied out of a layer: cells[x + size_x * (z + size_z * y)].
struct VoxStamp {
    Cell size{0, 0, 0};
    std::vector<uint8_t> cells;
    uint8_t at(int x, int y, int z) const { return cells[size_t(x + size[0] * (z + size[2] * y))]; }
    bool empty() const { return cells.empty(); }
};

// A quarter turn about y, `turns` times (clockwise seen from above), then
// mirrored along x when `flip`.
VoxStamp turn_stamp(const VoxStamp& stamp, int turns, bool flip);

// Stamps are at most this many cubes a side, and this many cells, once
// read or scaled (a 32-cube stamp at 0.5 m drawn in 0.125 m cubes is 128).
inline constexpr int kStampMaxSide = 256;
inline constexpr int64_t kStampMaxCells = int64_t(1) << 24;

// A .vox model as a stamp (the editor's built-in and saved stamps): the
// file's z is up and its y runs along -z, like vox_to_canvas, but up to
// kStampMaxSide a side. False when it is empty or larger.
bool stamp_from_vox(const VoxWorld& world, VoxStamp& out);

// A stamp drawn in another cube size: each cube becomes `up`³ cubes, or
// each block of `down`³ cubes becomes one (filled when at least a quarter
// of the block is, in its most common colour; ties take the lower colour).
// One of up and down is 1. Empty when the result would be too big.
VoxStamp scale_stamp(const VoxStamp& stamp, int up, int down);

// Recolours every cube through `map` (map[0] stays 0: air stays air).
void map_stamp(VoxStamp& stamp, const std::array<uint8_t, 256>& map);

struct BrickRef {
    int layer = 0;
    Cell brick{0, 0, 0};
    bool operator==(const BrickRef&) const = default;
};

class VoxelWorld {
public:
    std::vector<VoxelLayer> layers;

    // Every edit to a mirrored axis (0 x or 2 z, -1 none) also lands on the
    // other side of a plane at `plane2` in doubled cubes (even: between
    // cubes, odd: through a cube's centre): cube c mirrors to plane2 - 1 - c.
    void set_mirror(int axis, int plane2);
    int mirror_axis() const { return mirror_axis_; }

    // Undo steps: every operation is one step unless it runs between
    // begin_step() and end_step() (a drag that places many cubes).
    void begin_step();
    void end_step();

    // Operations return the cells changed (0 for none) or -1 when refused
    // (bad layer, too big, outside the cell limit). Boxes are inclusive.
    int64_t set(int layer, const Cell& c, uint8_t colour, EditMode mode = EditMode::Set);
    int64_t box(int layer, const Cell& a, const Cell& b, uint8_t colour, EditMode mode = EditMode::Set,
                bool hollow = false);
    int64_t line(int layer, const Cell& a, const Cell& b, uint8_t colour, EditMode mode = EditMode::Set);
    // radius in cubes from the centre cube's middle; dome keeps the top half.
    int64_t sphere(int layer, const Cell& centre, double radius, uint8_t colour, EditMode mode = EditMode::Set,
                   bool dome = false);
    // Floods the flat area through `start` across the plane facing `axis`
    // (0, 1, 2): cells of start's colour (air too, then within the bounds),
    // edge-connected, at most kFillMaxCells.
    int64_t fill(int layer, const Cell& start, int axis, uint8_t colour);
    // Recolours every `from` cube in the box to `to`. Recolouring cubes
    // (from > 0) walks only existing bricks, so the box may be the whole
    // layer; recolouring air is held to kEditMaxCells.
    int64_t replace(int layer, const Cell& a, const Cell& b, uint8_t from, uint8_t to);
    // Cubes of each colour in a layer (index 0 unused).
    std::array<int64_t, 256> colour_counts(int layer) const;
    // Pushes (distance > 0) or pulls (< 0) the flat face of same-colour
    // cubes at `start` whose `normal` side is open, by whole cubes.
    int64_t extrude(int layer, const Cell& start, const Cell& normal, int distance);
    // Paste writes the stamp's cubes (air in a stamp is left alone) with
    // its low corner at `at`.
    int64_t paste(int layer, const VoxStamp& stamp, const Cell& at, EditMode mode = EditMode::Set);
    // Moves the box's cubes by `offset`, turned about the box's own low
    // corner first (one undo step).
    int64_t move(int layer, const Cell& a, const Cell& b, const Cell& offset, int turns = 0, bool flip = false);
    VoxStamp copy(int layer, const Cell& a, const Cell& b) const;

    bool undo();
    bool redo();
    int undo_steps() const { return int(undo_.size()); }
    int redo_steps() const { return int(redo_.size()); }
    size_t history_bytes() const { return history_bytes_; }
    void clear_history();

    // Bricks to remesh since the last call: the changed ones and any
    // neighbour whose faces or corner shading they touch.
    std::vector<BrickRef> take_dirty();
    // Marks every brick of a layer (loaded, palette changed).
    void mark_layer(int layer);

private:
    struct Diff {
        int layer = 0;
        uint64_t key = 0;
        std::vector<uint8_t> before, after;  // run-length cells
    };
    struct Step {
        std::vector<Diff> diffs;
        size_t bytes = 0;
    };

    bool valid(int layer) const { return layer >= 0 && size_t(layer) < layers.size(); }
    // The single write path: history snapshot, mode, mirror.
    bool write(int layer, const Cell& c, uint8_t colour, EditMode mode);
    bool write_one(int layer, const Cell& c, uint8_t colour, EditMode mode);
    void open_step();
    void close_step();
    void apply_diff(const Diff& d, bool forward);
    void mark_changed(int layer, const Cell& brick, const Brick* before, const Brick* after);

    int mirror_axis_ = -1;
    int mirror_plane2_ = 0;
    int depth_ = 0;  // begin_step nesting
    int64_t changed_ = 0;
    // Per layer: bricks as they were when the open step first touched them
    // (null: the brick did not exist yet). A deque: growing it never moves
    // the maps, which MSVC's vector would copy (their move may throw).
    std::deque<std::unordered_map<uint64_t, std::unique_ptr<Brick>>> snapshots_;
    std::deque<Step> undo_, redo_;
    size_t history_bytes_ = 0;
    std::vector<std::unordered_set<uint64_t>> dirty_;  // per layer
};

// Meshing ----------------------------------------------------------------------

// A brick and a one-cell border copied out of its layer (factor 1), or the
// 2x coarse copy of a 32-cube block (factor 2: brick names the coarse
// brick), ready for a worker.
struct BrickPatch {
    int factor = 1;
    Cell brick{0, 0, 0};
    VoxelCanvas cells;  // 18 a side: cell (1, 1, 1) is the brick's first
    int bottom = -1;    // the patch row that is the layer's floor, or -1
    bool empty = true;  // the brick itself has no cubes
};

BrickPatch brick_patch(const VoxelLayer& layer, const Cell& brick, int factor = 1);

struct BrickMeshes {
    CanvasMesh solid;  // voxel colours
    CanvasMesh glow;   // glow colours (drawn unshaded)
    CanvasMesh water;  // water colours (see-through)
    bool empty() const { return solid.idx.empty() && glow.idx.empty() && water.idx.empty(); }
};

// Meshes a patch; positions are metres from the brick's low corner, which
// sits at origin + voxel * factor * 16 * brick. `linear` is
// VoxelLayer::linear_palette().
BrickMeshes mesh_patch(const BrickPatch& patch, const std::array<std::array<float, 3>, 256>& linear,
                       const std::array<VoxMaterial, 256>& material, double voxel);

// Picking: the first cube a ray (metres in the space, from origin along
// dir) meets in a layer within max_metres; normal is the face it entered
// through ({0, 0, 0} when the ray starts inside a cube).
struct VoxelHit {
    bool hit = false;
    Cell cell{0, 0, 0};
    Cell normal{0, 0, 0};
    double distance = 0.0;  // metres along the ray
};
VoxelHit pick_layer(const VoxelLayer& layer, const std::array<double, 3>& origin, const std::array<double, 3>& dir,
                    double max_metres);

// Colliders: the kit's auto_boxes over a layer's solid cubes (water lets
// people wade), as [lo, hi) cells.
std::vector<std::pair<Cell, Cell>> layer_auto_boxes(const VoxelLayer& layer);

}  // namespace webspace::core
