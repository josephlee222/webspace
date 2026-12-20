#pragma once
// Build canvases in the app (0.4.0 M20-C, docs/logic.md "Canvases"): a box
// of small blocks the room keeps and visitors edit.
//
// - VoxelCanvas holds the cells (one byte each, 0 empty, else a palette
//   colour from 1), numbered x + size_x * (z + size_z * y) like the room.
// - mesh_canvas() is the voxel kit's greedy mesher (tools/gltfgen/voxmesh.py
//   mesh_grid, solid colours only): visible faces merged into quads, corner
//   shading baked into the colour, grain UVs, so a canvas looks like the
//   scene around it. It meshes one region (an 8-block cube) at a time so an
//   edit remeshes little; tests compare it with the Python output.
// - coarsen() makes the 2x copy drawn far away.
// - pick_canvas() walks a ray through the grid (the build view's cursor).
// - read_vox() reads MagicaVoxel files (blueprints) like the kit does.
//
// Pure functions over plain data: safe on worker threads (rule 4).

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace webspace::core {

inline constexpr int kCanvasMaxSide = 32;
inline constexpr int kCanvasBlock = 8;  // mesh region side, in cells
inline constexpr int kCanvasEditBytes = 3;
inline constexpr int kCanvasMaxEdits = 64;  // per Build message
inline constexpr int kCanvasMaxColours = 63;

struct CanvasEdit {
    uint16_t index = 0;
    uint8_t colour = 0;
    bool operator==(const CanvasEdit&) const = default;
};

// Packed edits: 3 bytes each, index little-endian then colour. False for
// a torn buffer or more than max_edits (a Build message's limit; the
// room's batches can hold more: one tick of a builder's edits).
bool decode_canvas_edits(std::span<const uint8_t> packed, std::vector<CanvasEdit>& out,
                         size_t max_edits = kCanvasMaxEdits);
std::vector<uint8_t> encode_canvas_edits(std::span<const CanvasEdit> edits);

// Run-length cells: pairs (run length - 1, colour) covering exactly n cells.
bool decode_canvas_cells(std::span<const uint8_t> rle, size_t n, std::vector<uint8_t>& out);
std::vector<uint8_t> encode_canvas_cells(std::span<const uint8_t> cells);

class VoxelCanvas {
public:
    VoxelCanvas() = default;
    VoxelCanvas(int sx, int sy, int sz) { resize(sx, sy, sz); }

    // Empties the canvas at a new size (1 to kCanvasMaxSide a side); false
    // and unchanged for a bad size.
    bool resize(int sx, int sy, int sz);
    int size(int axis) const { return size_[axis]; }
    std::array<int, 3> size() const { return size_; }
    size_t cells_count() const { return cells_.size(); }
    int index(int x, int y, int z) const { return x + size_[0] * (z + size_[2] * y); }
    bool inside(int x, int y, int z) const {
        return x >= 0 && y >= 0 && z >= 0 && x < size_[0] && y < size_[1] && z < size_[2];
    }
    // The colour at (x, y, z); 0 outside.
    uint8_t at(int x, int y, int z) const { return inside(x, y, z) ? cells_[index(x, y, z)] : 0; }
    void set(int x, int y, int z, uint8_t c) {
        if (inside(x, y, z)) cells_[index(x, y, z)] = c;
    }
    const std::vector<uint8_t>& cells() const { return cells_; }
    // Replaces every cell; false (unchanged) when the bytes don't fit.
    bool set_cells(std::span<const uint8_t> cells);
    bool set_rle(std::span<const uint8_t> rle);
    // Applies edits; out-of-range indexes are skipped. `touched` (when
    // given) gets the mesh regions to redo: the edited cell's and any
    // neighbour region whose faces or corner shading it changes.
    void apply(std::span<const CanvasEdit> edits, std::vector<int>* touched = nullptr);
    int count() const;  // filled cells

    // Mesh regions: kCanvasBlock cells a side.
    int regions(int axis) const { return (size_[axis] + kCanvasBlock - 1) / kCanvasBlock; }
    int region_count() const { return regions(0) * regions(1) * regions(2); }
    int region_id(int rx, int ry, int rz) const { return rx + regions(0) * (rz + regions(2) * ry); }

private:
    std::array<int, 3> size_{0, 0, 0};
    std::vector<uint8_t> cells_;
};

struct CanvasMesh {
    std::vector<float> pos;  // x, y, z per vertex: metres from the canvas's low corner
    std::vector<float> nrm;  // x, y, z
    std::vector<float> col;  // linear r, g, b with corner shading
    std::vector<float> uv;   // grain: one texel per cell, 16 a tile
    std::vector<uint32_t> idx;
    size_t vertices() const { return pos.size() / 3; }
    size_t triangles() const { return idx.size() / 3; }
};

struct CanvasMeshOptions {
    float voxel = 0.25f;
    // The region to mesh, in cells [lo, hi); hi 0 = the whole canvas.
    std::array<int, 3> lo{0, 0, 0};
    std::array<int, 3> hi{0, 0, 0};
    // Quads also stop every `chunk` cells along x and z (the kit's chunks).
    int chunk = kCanvasBlock;
    // Faces looking down out of the bottom layer are never seen.
    bool hide_bottom = true;
    // The cell row whose downward faces hide_bottom drops (the editor's
    // padded bricks put a layer's floor above row 0).
    int bottom = 0;
    // Materials (the editor's layers; empty spans = every colour opaque, as
    // canvases are). group[c]: 0 opaque (hides any neighbour's face and
    // shades corners), otherwise a see-through kind (water) that hides only
    // faces of its own kind. emit[c] != 0: colour c gets faces in this mesh.
    // Both hold 256 entries when given.
    std::span<const uint8_t> group;
    std::span<const uint8_t> emit;
};

// The visible faces of a region, merged. palette[i] is colour i's linear
// RGB (palette[0] unused); a cell whose colour is past the palette shows
// as palette's last colour.
CanvasMesh mesh_canvas(const VoxelCanvas& canvas, std::span<const std::array<float, 3>> palette,
                       const CanvasMeshOptions& options);

// Corner brightness by how many of a corner's 3 neighbours are solid.
inline constexpr std::array<float, 4> kCanvasAo{1.0f, 0.8f, 0.64f, 0.52f};
inline constexpr int kCanvasGrain = 16;

// A copy `factor` times coarser: a coarse cell is filled when at least
// `min_filled` of its cells are, with their most common colour.
VoxelCanvas coarsen(const VoxelCanvas& canvas, int factor, int min_filled);

struct CanvasHit {
    bool hit = false;
    std::array<int, 3> cell{0, 0, 0};    // the filled cell hit, or the floor cell under an empty spot
    std::array<int, 3> normal{0, 0, 0};  // the face it entered through
    std::array<int, 3> place{0, 0, 0};   // where a new block would go (cell + normal)
    bool place_inside = false;           // place is within the canvas
    bool floor = false;                  // hit the canvas's floor, not a block
    float distance = 0.0f;               // along the ray, in cells
};

// Walks a ray (in cell units, from the canvas's low corner) through the
// grid: the first filled cell, else the canvas's floor (y = 0) inside its
// footprint. max_distance in cells.
CanvasHit pick_canvas(const VoxelCanvas& canvas, std::array<float, 3> origin, std::array<float, 3> dir,
                      float max_distance);

// A MagicaVoxel file: every model placed in one grid by the scene graph's
// translations (rotations refused, hidden nodes skipped), as the voxel kit
// and wsd read it. cells[x + size_x * (y + size_y * z)] in the file's axes
// (z up); palette[i - 1] is colour i's RGBA.
struct VoxWorld {
    std::array<int, 3> size{0, 0, 0};
    std::array<int, 3> corner{0, 0, 0};
    std::vector<uint8_t> cells;
    std::array<std::array<uint8_t, 4>, 256> palette{};
};

// allow_empty: a file with no models (an empty layer the kit saved) reads
// as no cells and its palette instead of an error.
bool read_vox(std::span<const uint8_t> data, VoxWorld& out, std::string* error = nullptr, bool allow_empty = false);

// A .vox as canvas cells: x stays, the file's z is the canvas's y (up) and
// the file's y runs along the canvas's -z. False when it is larger than
// kCanvasMaxSide a side.
bool vox_to_canvas(const VoxWorld& world, VoxelCanvas& out);

// A blueprint outline over a canvas (both from the low corner): the cells
// still to build (the blueprint's colour is not there yet) and the extra
// blocks (filled where the blueprint is empty). Entries are
// index * 2 + (1 for an extra), in index order.
std::vector<int> ghost_diff(const VoxelCanvas& canvas, const VoxelCanvas& blueprint);

// A player's key id as the room shows it (canvas owner, player.key): the
// first 12 characters of the lower-case base32 SHA-256 of their key text
// (server/internal/logic KeyID).
std::string canvas_key_id(std::string_view key);

}  // namespace webspace::core
