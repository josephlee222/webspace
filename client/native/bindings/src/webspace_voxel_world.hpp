#pragma once
// The editor's world for GDScript (0.4.0 M23-A, core/voxedit.hpp). One
// WebspaceVoxelWorld holds a source's layers; every method locks, so the
// editor meshes bricks on WorkerThreadPool tasks while the main thread
// edits:
//
//   var doc = WebspaceVoxelWorld.parse_source(text)    # ints stay ints
//   var w := WebspaceVoxelWorld.new()
//   w.add_layer(doc.layers[0], vox_bytes)              # "" or the error
//   w.box(0, Vector3i(0, 0, 0), Vector3i(3, 1, 3), 5)  # cubes changed
//   w.undo()
//   for i in range(0, dirty.size(), 4): ...           # w.take_dirty()
//   var m := w.mesh_brick(layer, brick)                # on a worker:
//        # {solid, glow, water: ArrayMesh arrays or [], origin: Vector3}
//   w.fit_bounds(0); doc.layers[0].bounds = w.layer_bounds(0)
//   FileAccess...store_buffer(w.write_layer(0))        # the kit's bytes
//   text = WebspaceVoxelWorld.dump_source(doc)         # the kit's text
//
// Cells are Vector3i cubes from the layer's origin (y up). Modes: 0 set,
// 1 only into air, 2 only over cubes (paint). Operations return the cubes
// changed, or -1 when refused (too big, bad layer).

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/variant.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

#include <mutex>

#include "webspace/core/voxedit.hpp"

namespace webspace {

class WebspaceVoxelWorld : public godot::RefCounted {
    GDCLASS(WebspaceVoxelWorld, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    // Source documents: Dictionaries keeping key order and int vs float.
    static godot::Variant parse_source(const godot::String& text);
    static godot::String dump_source(const godot::Variant& doc);
    static godot::Dictionary read_stamp(const godot::PackedByteArray& vox);
    static godot::Dictionary fit_stamp(const godot::Dictionary& stamp, int64_t up, int64_t down,
                                       const godot::PackedByteArray& map);

    // Layers. `entry` is the layer's voxspace.json object; `vox` its file
    // (empty bytes: a new empty layer). Adding or removing a layer clears
    // undo.
    godot::String add_layer(const godot::Dictionary& entry, const godot::PackedByteArray& vox);
    // New settings (materials, collide, name, cube size, bounds) for a
    // layer, keeping its cubes; "" or the error.
    godot::String set_layer_entry(int64_t layer, const godot::Dictionary& entry);
    void remove_layer(int64_t layer);
    int64_t layer_count() const;
    godot::String layer_name(int64_t layer) const;
    int64_t layer_cubes(int64_t layer) const;
    double layer_voxel(int64_t layer) const;
    godot::Vector3 layer_origin(int64_t layer) const;
    // {lo: [x, y, z], hi: [x, y, z]} in metres as the kit writes them.
    godot::Dictionary layer_bounds(int64_t layer) const;
    bool fit_bounds(int64_t layer);
    godot::PackedByteArray write_layer(int64_t layer) const;
    godot::PackedColorArray get_palette(int64_t layer) const;  // 255 sRGB colours, colour 1 first
    void set_colour(int64_t layer, int64_t colour, const godot::Color& srgb);
    int64_t memory() const;
    // Cubes of each colour (256 entries, index 0 unused).
    godot::PackedInt64Array colour_counts(int64_t layer) const;
    // {lo: Vector3i, hi: Vector3i} round the layer's cubes (both inclusive); {} when none.
    godot::Dictionary layer_extent(int64_t layer) const;

    // Cells and edits.
    int64_t get_cell(int64_t layer, const godot::Vector3i& cell) const;
    int64_t set_cell(int64_t layer, const godot::Vector3i& cell, int64_t colour, int64_t mode);
    int64_t box(int64_t layer, const godot::Vector3i& a, const godot::Vector3i& b, int64_t colour, int64_t mode,
                bool hollow);
    int64_t line(int64_t layer, const godot::Vector3i& a, const godot::Vector3i& b, int64_t colour, int64_t mode);
    int64_t sphere(int64_t layer, const godot::Vector3i& centre, double radius, int64_t colour, int64_t mode,
                   bool dome);
    int64_t fill(int64_t layer, const godot::Vector3i& start, int64_t axis, int64_t colour);
    int64_t replace_colour(int64_t layer, const godot::Vector3i& a, const godot::Vector3i& b, int64_t from, int64_t to);
    int64_t extrude(int64_t layer, const godot::Vector3i& start, const godot::Vector3i& normal, int64_t distance);
    // {size: Vector3i, cells: PackedByteArray} (x + sx * (z + sz * y)).
    godot::Dictionary copy(int64_t layer, const godot::Vector3i& a, const godot::Vector3i& b) const;
    int64_t paste(int64_t layer, const godot::Dictionary& stamp, const godot::Vector3i& at, int64_t turns, bool flip,
                  int64_t mode);
    int64_t move(int64_t layer, const godot::Vector3i& a, const godot::Vector3i& b, const godot::Vector3i& offset,
                 int64_t turns, bool flip);
    void set_mirror(int64_t axis, int64_t plane2);
    void begin_step();
    void end_step();
    bool undo();
    bool redo();
    bool can_undo() const;
    bool can_redo() const;
    int64_t history_bytes() const;

    // Meshing and colliders.
    // (layer, bx, by, bz) per brick to remesh since the last call.
    godot::PackedInt32Array take_dirty();
    // (bx, by, bz) per brick of a layer (its first meshing).
    godot::PackedInt32Array layer_bricks(int64_t layer) const;
    godot::Dictionary mesh_brick(int64_t layer, const godot::Vector3i& brick, int64_t factor) const;
    // The nearest cube a ray (metres in the space) meets among `layers`:
    // {hit, layer, cell: Vector3i, normal: Vector3i, distance (metres)}.
    godot::Dictionary pick(const godot::PackedInt32Array& layers, const godot::Vector3& origin,
                           const godot::Vector3& dir, double max_metres) const;
    // (centre x, y, z, size x, y, z) per box, metres in the space.
    godot::PackedFloat32Array auto_boxes(int64_t layer) const;

private:
    bool valid(int64_t layer) const { return layer >= 0 && static_cast<size_t>(layer) < world_.layers.size(); }

    mutable std::mutex mu_;
    core::VoxelWorld world_;
};

}  // namespace webspace
