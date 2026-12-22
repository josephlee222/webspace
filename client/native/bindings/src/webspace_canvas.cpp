#include "webspace_canvas.hpp"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/color.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>

#include "core_bindings.hpp"
#include "webspace/core/voxedit.hpp"
#include "webspace/proto/contract_generated.h"

namespace webspace {

using godot::Array;
using godot::D_METHOD;
using godot::Dictionary;
using godot::PackedByteArray;
using godot::PackedInt32Array;
using godot::String;
using godot::Vector3;
using godot::Vector3i;

namespace {

std::span<const uint8_t> view(const PackedByteArray& b) {
    return {b.ptr(), static_cast<size_t>(b.size())};
}

Vector3i vec(const std::array<int, 3>& a) {
    return {a[0], a[1], a[2]};
}

float srgb_to_linear(float v) {
    return v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f);
}

// Mesh arrays for ArrayMesh.add_surface_from_arrays. The core winds
// triangles counter-clockwise (glTF); Godot's front faces are clockwise,
// so each triangle is turned around here, as Godot's glTF importer does.
// Colours stay linear, as the voxel kit writes COLOR_0.
Array arrays_of(const core::CanvasMesh& m) {
    if (m.idx.empty()) return {};
    const int64_t nv = static_cast<int64_t>(m.vertices());
    godot::PackedVector3Array pos, nrm;
    godot::PackedColorArray col;
    godot::PackedVector2Array uv;
    pos.resize(nv);
    nrm.resize(nv);
    col.resize(nv);
    uv.resize(nv);
    Vector3* p = pos.ptrw();
    Vector3* n = nrm.ptrw();
    godot::Color* c = col.ptrw();
    godot::Vector2* t = uv.ptrw();
    for (int64_t i = 0; i < nv; ++i) {
        const size_t k = static_cast<size_t>(i);
        p[i] = Vector3(m.pos[k * 3], m.pos[k * 3 + 1], m.pos[k * 3 + 2]);
        n[i] = Vector3(m.nrm[k * 3], m.nrm[k * 3 + 1], m.nrm[k * 3 + 2]);
        c[i] = godot::Color(m.col[k * 3], m.col[k * 3 + 1], m.col[k * 3 + 2]);
        t[i] = godot::Vector2(m.uv[k * 2], m.uv[k * 2 + 1]);
    }
    PackedInt32Array idx;
    idx.resize(static_cast<int64_t>(m.idx.size()));
    int32_t* ix = idx.ptrw();
    for (size_t i = 0; i < m.idx.size(); i += 3) {
        ix[i] = static_cast<int32_t>(m.idx[i]);
        ix[i + 1] = static_cast<int32_t>(m.idx[i + 2]);
        ix[i + 2] = static_cast<int32_t>(m.idx[i + 1]);
    }
    Array out;
    out.resize(godot::Mesh::ARRAY_MAX);
    out[godot::Mesh::ARRAY_VERTEX] = pos;
    out[godot::Mesh::ARRAY_NORMAL] = nrm;
    out[godot::Mesh::ARRAY_COLOR] = col;
    out[godot::Mesh::ARRAY_TEX_UV] = uv;
    out[godot::Mesh::ARRAY_INDEX] = idx;
    return out;
}

// A region's first cell (region ids as VoxelCanvas::region_id numbers them).
Vector3i origin_of(const core::VoxelCanvas& c, int64_t id) {
    const int rx = c.regions(0), rz = c.regions(2);
    if (rx == 0 || id < 0 || id >= c.region_count()) return {};
    const int i = static_cast<int>(id);
    return {(i % rx) * core::kCanvasBlock, (i / (rx * rz)) * core::kCanvasBlock, ((i / rx) % rz) * core::kCanvasBlock};
}

}  // namespace

Array canvas_mesh_arrays(const core::CanvasMesh& m) {
    return arrays_of(m);
}

void WebspaceCanvas::_bind_methods() {
    using C = WebspaceCanvas;
    godot::ClassDB::bind_method(D_METHOD("resize", "size"), &C::resize);
    godot::ClassDB::bind_method(D_METHOD("get_size"), &C::get_size);
    godot::ClassDB::bind_method(D_METHOD("set_cells", "cells"), &C::set_cells);
    godot::ClassDB::bind_method(D_METHOD("get_cells"), &C::get_cells);
    godot::ClassDB::bind_method(D_METHOD("to_vox", "srgb"), &C::to_vox);
    godot::ClassDB::bind_method(D_METHOD("set_palette", "srgb", "stored_srgb"), &C::set_palette, DEFVAL(false));
    godot::ClassDB::bind_method(D_METHOD("apply_edits", "packed"), &C::apply_edits);
    godot::ClassDB::bind_method(D_METHOD("paste", "source"), &C::paste);
    godot::ClassDB::bind_method(D_METHOD("get_cell", "cell"), &C::get_cell);
    godot::ClassDB::bind_method(D_METHOD("get_index", "cell"), &C::get_index);
    godot::ClassDB::bind_method(D_METHOD("count"), &C::count);
    godot::ClassDB::bind_method(D_METHOD("get_regions"), &C::get_regions);
    godot::ClassDB::bind_method(D_METHOD("region_origin", "id"), &C::region_origin);
    godot::ClassDB::bind_method(D_METHOD("mesh_region", "id", "voxel"), &C::mesh_region);
    godot::ClassDB::bind_method(D_METHOD("mesh_coarse", "voxel", "factor", "min_filled"), &C::mesh_coarse);
    godot::ClassDB::bind_method(D_METHOD("mesh_whole", "voxel"), &C::mesh_whole);
    godot::ClassDB::bind_method(D_METHOD("pick", "origin", "dir", "max_distance"), &C::pick);
    godot::ClassDB::bind_method(D_METHOD("ghost_buffer", "blueprint", "voxel", "missing", "extra"), &C::ghost_buffer);
    godot::ClassDB::bind_static_method("WebspaceCanvas", D_METHOD("read_blueprint", "bytes"), &C::read_blueprint);
    godot::ClassDB::bind_static_method("WebspaceCanvas", D_METHOD("pack_edits", "indexes", "colours"), &C::pack_edits);
    godot::ClassDB::bind_static_method("WebspaceCanvas", D_METHOD("key_id", "key"), &C::key_id);
    godot::ClassDB::bind_integer_constant(get_class_static(), "", "BLOCK", core::kCanvasBlock);
}

bool WebspaceCanvas::resize(const Vector3i& size) {
    std::lock_guard lock(mu_);
    return canvas_.resize(size.x, size.y, size.z);
}

Vector3i WebspaceCanvas::get_size() const {
    std::lock_guard lock(mu_);
    return vec(canvas_.size());
}

bool WebspaceCanvas::set_cells(const PackedByteArray& cells) {
    std::lock_guard lock(mu_);
    return canvas_.set_cells(view(cells));
}

PackedByteArray WebspaceCanvas::get_cells() const {
    std::lock_guard lock(mu_);
    PackedByteArray out;
    out.resize(static_cast<int64_t>(canvas_.cells_count()));
    if (!canvas_.cells().empty()) std::memcpy(out.ptrw(), canvas_.cells().data(), canvas_.cells().size());
    return out;
}

PackedByteArray WebspaceCanvas::to_vox(const godot::PackedColorArray& srgb) const {
    std::vector<std::array<uint8_t, 3>> colours;
    const int64_t n = std::min<int64_t>(srgb.size(), 255);
    colours.reserve(size_t(n));
    for (int64_t i = 0; i < n; ++i) {
        const godot::Color c = srgb[i];
        colours.push_back({uint8_t(std::lround(std::clamp(c.r, 0.0f, 1.0f) * 255.0f)),
                           uint8_t(std::lround(std::clamp(c.g, 0.0f, 1.0f) * 255.0f)),
                           uint8_t(std::lround(std::clamp(c.b, 0.0f, 1.0f) * 255.0f))});
    }
    std::vector<uint8_t> bytes;
    {
        std::lock_guard lock(mu_);
        bytes = core::canvas_to_vox(canvas_, colours);
    }
    PackedByteArray out;
    out.resize(static_cast<int64_t>(bytes.size()));
    if (!bytes.empty()) std::memcpy(out.ptrw(), bytes.data(), bytes.size());
    return out;
}

void WebspaceCanvas::set_palette(const godot::PackedColorArray& srgb, bool stored_srgb) {
    std::vector<std::array<float, 3>> pal{{0.0f, 0.0f, 0.0f}};
    const int64_t n = std::min<int64_t>(srgb.size(), contract::kMaxCanvasColours);
    for (int64_t i = 0; i < n; ++i) {
        const godot::Color c = srgb[i];
        if (stored_srgb) {
            pal.push_back({c.r, c.g, c.b});
        } else {
            pal.push_back({srgb_to_linear(c.r), srgb_to_linear(c.g), srgb_to_linear(c.b)});
        }
    }
    std::lock_guard lock(mu_);
    palette_ = std::move(pal);
}

PackedInt32Array WebspaceCanvas::apply_edits(const PackedByteArray& packed) {
    std::vector<core::CanvasEdit> edits;
    PackedInt32Array out;
    // The room's batches hold one tick of a builder's edits: no 64 limit.
    if (!core::decode_canvas_edits(view(packed), edits, SIZE_MAX)) return out;
    std::vector<int> touched;
    {
        std::lock_guard lock(mu_);
        canvas_.apply(edits, &touched);
    }
    for (int id : touched) out.push_back(id);
    return out;
}

void WebspaceCanvas::paste(const godot::Ref<WebspaceCanvas>& source) {
    if (source.is_null() || source.ptr() == this) return;
    core::VoxelCanvas from;
    std::vector<std::array<float, 3>> unused;
    source->snapshot(from, unused);
    std::lock_guard lock(mu_);
    std::array<int, 3> size = canvas_.size();
    canvas_.resize(std::max(1, size[0]), std::max(1, size[1]), std::max(1, size[2]));
    for (int y = 0; y < size[1]; ++y) {
        for (int z = 0; z < size[2]; ++z) {
            for (int x = 0; x < size[0]; ++x) canvas_.set(x, y, z, from.at(x, y, z));
        }
    }
}

int64_t WebspaceCanvas::get_cell(const Vector3i& cell) const {
    std::lock_guard lock(mu_);
    return canvas_.at(cell.x, cell.y, cell.z);
}

int64_t WebspaceCanvas::get_index(const Vector3i& cell) const {
    std::lock_guard lock(mu_);
    return canvas_.inside(cell.x, cell.y, cell.z) ? canvas_.index(cell.x, cell.y, cell.z) : -1;
}

int64_t WebspaceCanvas::count() const {
    std::lock_guard lock(mu_);
    return canvas_.count();
}

Vector3i WebspaceCanvas::get_regions() const {
    std::lock_guard lock(mu_);
    return {canvas_.regions(0), canvas_.regions(1), canvas_.regions(2)};
}

Vector3i WebspaceCanvas::region_origin(int64_t id) const {
    std::lock_guard lock(mu_);
    return origin_of(canvas_, id);
}

void WebspaceCanvas::snapshot(core::VoxelCanvas& canvas, std::vector<std::array<float, 3>>& palette) const {
    std::lock_guard lock(mu_);
    canvas = canvas_;
    palette = palette_;
}

Array WebspaceCanvas::mesh_region(int64_t id, double voxel) const {
    core::VoxelCanvas canvas;
    std::vector<std::array<float, 3>> palette;
    snapshot(canvas, palette);
    if (id < 0 || id >= canvas.region_count()) return {};
    const Vector3i o = origin_of(canvas, id);
    core::CanvasMeshOptions opt;
    opt.voxel = static_cast<float>(voxel);
    opt.lo = {o.x, o.y, o.z};
    opt.hi = {o.x + core::kCanvasBlock, o.y + core::kCanvasBlock, o.z + core::kCanvasBlock};
    return arrays_of(core::mesh_canvas(canvas, palette, opt));
}

Array WebspaceCanvas::mesh_whole(double voxel) const {
    core::VoxelCanvas canvas;
    std::vector<std::array<float, 3>> palette;
    snapshot(canvas, palette);
    core::CanvasMeshOptions opt;
    opt.voxel = static_cast<float>(voxel);
    return arrays_of(core::mesh_canvas(canvas, palette, opt));
}

Array WebspaceCanvas::mesh_coarse(double voxel, int64_t factor, int64_t min_filled) const {
    core::VoxelCanvas canvas;
    std::vector<std::array<float, 3>> palette;
    snapshot(canvas, palette);
    const int f = static_cast<int>(std::clamp<int64_t>(factor, 1, 8));
    const core::VoxelCanvas far = core::coarsen(canvas, f, static_cast<int>(min_filled));
    core::CanvasMeshOptions opt;
    opt.voxel = static_cast<float>(voxel) * static_cast<float>(f);
    opt.chunk = contract::kMaxCanvasSide;  // one draw: no need to stop quads
    return arrays_of(core::mesh_canvas(far, palette, opt));
}

Dictionary WebspaceCanvas::pick(const Vector3& origin, const Vector3& dir, double max_distance) const {
    core::CanvasHit hit;
    {
        std::lock_guard lock(mu_);
        hit = core::pick_canvas(
            canvas_, {static_cast<float>(origin.x), static_cast<float>(origin.y), static_cast<float>(origin.z)},
            {static_cast<float>(dir.x), static_cast<float>(dir.y), static_cast<float>(dir.z)},
            static_cast<float>(max_distance));
    }
    Dictionary d;
    d["hit"] = hit.hit;
    d["floor"] = hit.floor;
    d["cell"] = vec(hit.cell);
    d["normal"] = vec(hit.normal);
    d["place"] = vec(hit.place);
    d["place_inside"] = hit.place_inside;
    d["distance"] = hit.distance;
    return d;
}

godot::PackedFloat32Array WebspaceCanvas::ghost_buffer(const godot::Ref<WebspaceCanvas>& blueprint, double voxel,
                                                       const godot::Color& missing, const godot::Color& extra) const {
    godot::PackedFloat32Array out;
    if (blueprint.is_null()) return out;
    core::VoxelCanvas shape, mine;
    std::vector<std::array<float, 3>> unused;
    blueprint->snapshot(shape, unused);
    snapshot(mine, unused);
    const std::vector<int> diff = core::ghost_diff(mine, shape);
    out.resize(static_cast<int64_t>(diff.size()) * 16);
    float* f = out.ptrw();
    const int sx = std::max(1, mine.size(0)), sz = std::max(1, mine.size(2));
    const float v = static_cast<float>(voxel);
    for (size_t k = 0; k < diff.size(); ++k) {
        const int i = diff[k] / 2;
        const bool is_extra = (diff[k] & 1) != 0;
        // A touch larger than the block, so an outline never fights its faces.
        const float s = v * (is_extra ? 1.04f : 1.02f);
        const float x = (float(i % sx) + 0.5f) * v, z = (float((i / sx) % sz) + 0.5f) * v,
                    y = (float(i / (sx * sz)) + 0.5f) * v;
        const godot::Color& c = is_extra ? extra : missing;
        const float row[16] = {s, 0, 0, x, 0, s, 0, y, 0, 0, s, z, c.r, c.g, c.b, c.a};
        std::memcpy(f + k * 16, row, sizeof(row));
    }
    return out;
}

Dictionary WebspaceCanvas::read_blueprint(const PackedByteArray& bytes) {
    Dictionary d;
    core::VoxWorld world;
    std::string error;
    core::VoxelCanvas canvas;
    const bool ok =
        core::read_vox(view(bytes), world, &error) && !world.cells.empty() && core::vox_to_canvas(world, canvas);
    d["ok"] = ok;
    if (!ok) {
        d["error"] = to_godot(error.empty() ? std::string("larger than a canvas or empty") : error);
        return d;
    }
    d["error"] = String();
    d["size"] = vec(canvas.size());
    PackedByteArray cells;
    cells.resize(static_cast<int64_t>(canvas.cells_count()));
    std::memcpy(cells.ptrw(), canvas.cells().data(), canvas.cells().size());
    d["cells"] = cells;
    return d;
}

PackedByteArray WebspaceCanvas::pack_edits(const PackedInt32Array& indexes, const PackedByteArray& colours) {
    std::vector<core::CanvasEdit> edits;
    const int64_t n = std::min(indexes.size(), colours.size());
    edits.reserve(static_cast<size_t>(n));
    for (int64_t i = 0; i < n; ++i) {
        if (indexes[i] < 0 || indexes[i] > 0xFFFF) continue;
        edits.push_back({static_cast<uint16_t>(indexes[i]), colours[i]});
    }
    const std::vector<uint8_t> packed = core::encode_canvas_edits(edits);
    PackedByteArray out;
    out.resize(static_cast<int64_t>(packed.size()));
    if (!packed.empty()) std::memcpy(out.ptrw(), packed.data(), packed.size());
    return out;
}

String WebspaceCanvas::key_id(const String& key) {
    return to_godot(core::canvas_key_id(to_std(key)));
}

}  // namespace webspace
