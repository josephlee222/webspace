#pragma once
// Build canvases for GDScript (core/canvas.hpp). One
// WebspaceCanvas per canvas holds its cells; every method is thread-safe,
// so SpaceCanvases meshes regions on WorkerThreadPool tasks while the main
// thread applies the room's edits:
//
//   var c := WebspaceCanvas.new()
//   c.resize(Vector3i(16, 16, 16)); c.set_palette(colours)   # sRGB Colors
//   c.set_cells(cells)                    # PackedByteArray, room order
//   var touched := c.apply_edits(packed)  # PackedInt32Array of region ids
//   var arrays := c.mesh_region(id, 0.25) # on a worker: ArrayMesh arrays
//                                         # ([] when the region is empty)
//   var all := c.mesh_whole(0.25)         # one mesh, for a canvas at rest
//   var far := c.mesh_coarse(0.25, 2, 3)  # the 2x copy, whole canvas
//   var hit := c.pick(origin, dir, 40.0)  # cell units from the low corner
//
//   var file := c.to_vox(colours)       # the cells as a .vox file
//
// Static helpers: read_blueprint(bytes) -> {ok, error, size: Vector3i,
// cells}, pack_edits(indexes, colours) -> PackedByteArray, key_id(key).

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include <array>
#include <mutex>
#include <vector>

#include "webspace/core/canvas.hpp"

namespace webspace {

// ArrayMesh arrays of a core mesh (winding turned for Godot); [] when empty.
godot::Array canvas_mesh_arrays(const core::CanvasMesh& m);

class WebspaceCanvas : public godot::RefCounted {
    GDCLASS(WebspaceCanvas, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    bool resize(const godot::Vector3i& size);
    godot::Vector3i get_size() const;
    bool set_cells(const godot::PackedByteArray& cells);
    godot::PackedByteArray get_cells() const;
    // The cells as a .vox file in `srgb` colours (colour 1 first): what
    // read_blueprint reads back (Save as a .vox file).
    godot::PackedByteArray to_vox(const godot::PackedColorArray& srgb) const;
    // The colours reach the mesh linear, or as they are for a material that
    // reads its mesh colours as sRGB.
    void set_palette(const godot::PackedColorArray& srgb, bool stored_srgb = false);
    godot::PackedInt32Array apply_edits(const godot::PackedByteArray& packed);
    // Replaces every cell with `source`'s, placed at the low corner (cut to
    // this canvas's size): a canvas's starting blocks from a .vox.
    void paste(const godot::Ref<WebspaceCanvas>& source);
    int64_t get_cell(const godot::Vector3i& cell) const;
    int64_t get_index(const godot::Vector3i& cell) const;
    int64_t count() const;
    godot::Vector3i get_regions() const;
    // Region id -> its first cell.
    godot::Vector3i region_origin(int64_t id) const;
    godot::Array mesh_region(int64_t id, double voxel) const;
    godot::Array mesh_coarse(double voxel, int64_t factor, int64_t min_filled) const;
    // The whole canvas in one mesh (one draw for a canvas nobody edits).
    godot::Array mesh_whole(double voxel) const;
    godot::Dictionary pick(const godot::Vector3& origin, const godot::Vector3& dir, double max_distance) const;
    // A MultiMesh buffer (TRANSFORM_3D with colours) of unit cubes over the
    // cells still to build for `blueprint` (colour `missing`) and the extra
    // blocks (`extra`), `voxel` metres each; its instance count is
    // size() / 16.
    godot::PackedFloat32Array ghost_buffer(const godot::Ref<WebspaceCanvas>& blueprint, double voxel,
                                           const godot::Color& missing, const godot::Color& extra) const;

    static godot::Dictionary read_blueprint(const godot::PackedByteArray& bytes);
    static godot::PackedByteArray pack_edits(const godot::PackedInt32Array& indexes,
                                             const godot::PackedByteArray& colours);
    static godot::String key_id(const godot::String& key);

private:
    // A copy of the cells and palette, taken under the lock, to mesh from.
    void snapshot(core::VoxelCanvas& canvas, std::vector<std::array<float, 3>>& palette) const;

    mutable std::mutex mu_;
    core::VoxelCanvas canvas_;
    std::vector<std::array<float, 3>> palette_{{0.0f, 0.0f, 0.0f}};
};

}  // namespace webspace
