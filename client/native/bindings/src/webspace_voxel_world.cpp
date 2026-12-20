#include "webspace_voxel_world.hpp"

#include <godot_cpp/core/class_db.hpp>

#include <algorithm>
#include <cmath>

#include "core_bindings.hpp"
#include "webspace_canvas.hpp"

namespace webspace {

using godot::Array;
using godot::D_METHOD;
using godot::Dictionary;
using godot::PackedByteArray;
using godot::PackedInt32Array;
using godot::String;
using godot::Variant;
using godot::Vector3;
using godot::Vector3i;

namespace {

constexpr int kMaxDepth = 64;

core::Cell cell_of(const Vector3i& v) {
    return {v.x, v.y, v.z};
}

uint8_t colour_of(int64_t c) {
    return static_cast<uint8_t>(std::clamp<int64_t>(c, 0, 255));
}

core::EditMode mode_of(int64_t m) {
    return m == 1 ? core::EditMode::Empty : m == 2 ? core::EditMode::Replace : core::EditMode::Set;
}

Variant to_variant(const core::JsonValue& v, int depth) {
    using K = core::JsonValue::Kind;
    switch (v.kind) {
        case K::Null:
            return {};
        case K::Bool:
            return v.boolean;
        case K::Number:
            return v.integer ? Variant(v.whole) : Variant(v.number);
        case K::Text:
            return to_godot(v.text);
        case K::List: {
            Array a;
            if (depth < kMaxDepth) {
                for (const core::JsonValue& item : v.items) a.push_back(to_variant(item, depth + 1));
            }
            return a;
        }
        case K::Map: {
            Dictionary d;
            if (depth < kMaxDepth) {
                for (size_t i = 0; i < v.items.size() && i < v.keys.size(); ++i) {
                    d[to_godot(v.keys[i])] = to_variant(v.items[i], depth + 1);
                }
            }
            return d;
        }
    }
    return {};
}

core::JsonValue to_json(const Variant& v, int depth) {
    using K = core::JsonValue::Kind;
    core::JsonValue out;
    if (depth > kMaxDepth) return out;
    switch (v.get_type()) {
        case Variant::BOOL:
            out.kind = K::Bool;
            out.boolean = static_cast<bool>(v);
            break;
        case Variant::INT:
            out.kind = K::Number;
            out.integer = true;
            out.whole = static_cast<int64_t>(v);
            out.number = static_cast<double>(out.whole);
            break;
        case Variant::FLOAT:
            out.kind = K::Number;
            out.number = static_cast<double>(v);
            break;
        case Variant::STRING:
        case Variant::STRING_NAME:
            out.kind = K::Text;
            out.text = to_std(String(v));
            break;
        case Variant::DICTIONARY: {
            out.kind = K::Map;
            const Dictionary d = v;
            const Array keys = d.keys();
            for (int64_t i = 0; i < keys.size(); ++i) {
                out.keys.push_back(to_std(String(keys[i])));
                out.items.push_back(to_json(d[keys[i]], depth + 1));
            }
            break;
        }
        case Variant::NIL:
            break;
        default:
            // Arrays and packed arrays of any kind.
            if (v.get_type() >= Variant::ARRAY && v.get_type() < Variant::VARIANT_MAX) {
                out.kind = K::List;
                const Array a = v;
                for (int64_t i = 0; i < a.size(); ++i) out.items.push_back(to_json(a[i], depth + 1));
            } else {
                out.kind = K::Text;
                out.text = to_std(String(v));
            }
            break;
    }
    return out;
}

Array list3(const std::array<double, 3>& v) {
    Array a;
    for (double x : v) a.push_back(x);
    return a;
}

}  // namespace

void WebspaceVoxelWorld::_bind_methods() {
    using C = WebspaceVoxelWorld;
    godot::ClassDB::bind_static_method("WebspaceVoxelWorld", D_METHOD("parse_source", "text"), &C::parse_source);
    godot::ClassDB::bind_static_method("WebspaceVoxelWorld", D_METHOD("dump_source", "doc"), &C::dump_source);
    godot::ClassDB::bind_static_method("WebspaceVoxelWorld", D_METHOD("read_stamp", "vox"), &C::read_stamp);
    godot::ClassDB::bind_static_method("WebspaceVoxelWorld", D_METHOD("fit_stamp", "stamp", "up", "down", "map"),
                                       &C::fit_stamp);
    godot::ClassDB::bind_method(D_METHOD("add_layer", "entry", "vox"), &C::add_layer);
    godot::ClassDB::bind_method(D_METHOD("set_layer_entry", "layer", "entry"), &C::set_layer_entry);
    godot::ClassDB::bind_method(D_METHOD("remove_layer", "layer"), &C::remove_layer);
    godot::ClassDB::bind_method(D_METHOD("layer_count"), &C::layer_count);
    godot::ClassDB::bind_method(D_METHOD("layer_name", "layer"), &C::layer_name);
    godot::ClassDB::bind_method(D_METHOD("layer_cubes", "layer"), &C::layer_cubes);
    godot::ClassDB::bind_method(D_METHOD("layer_voxel", "layer"), &C::layer_voxel);
    godot::ClassDB::bind_method(D_METHOD("layer_origin", "layer"), &C::layer_origin);
    godot::ClassDB::bind_method(D_METHOD("layer_bounds", "layer"), &C::layer_bounds);
    godot::ClassDB::bind_method(D_METHOD("fit_bounds", "layer"), &C::fit_bounds);
    godot::ClassDB::bind_method(D_METHOD("write_layer", "layer"), &C::write_layer);
    godot::ClassDB::bind_method(D_METHOD("get_palette", "layer"), &C::get_palette);
    godot::ClassDB::bind_method(D_METHOD("set_colour", "layer", "colour", "srgb"), &C::set_colour);
    godot::ClassDB::bind_method(D_METHOD("memory"), &C::memory);
    godot::ClassDB::bind_method(D_METHOD("colour_counts", "layer"), &C::colour_counts);
    godot::ClassDB::bind_method(D_METHOD("layer_extent", "layer"), &C::layer_extent);
    godot::ClassDB::bind_method(D_METHOD("get_cell", "layer", "cell"), &C::get_cell);
    godot::ClassDB::bind_method(D_METHOD("set_cell", "layer", "cell", "colour", "mode"), &C::set_cell, DEFVAL(0));
    godot::ClassDB::bind_method(D_METHOD("box", "layer", "a", "b", "colour", "mode", "hollow"), &C::box, DEFVAL(0),
                                DEFVAL(false));
    godot::ClassDB::bind_method(D_METHOD("line", "layer", "a", "b", "colour", "mode"), &C::line, DEFVAL(0));
    godot::ClassDB::bind_method(D_METHOD("sphere", "layer", "centre", "radius", "colour", "mode", "dome"), &C::sphere,
                                DEFVAL(0), DEFVAL(false));
    godot::ClassDB::bind_method(D_METHOD("fill", "layer", "start", "axis", "colour"), &C::fill);
    godot::ClassDB::bind_method(D_METHOD("replace_colour", "layer", "a", "b", "from", "to"), &C::replace_colour);
    godot::ClassDB::bind_method(D_METHOD("extrude", "layer", "start", "normal", "distance"), &C::extrude);
    godot::ClassDB::bind_method(D_METHOD("copy", "layer", "a", "b"), &C::copy);
    godot::ClassDB::bind_method(D_METHOD("paste", "layer", "stamp", "at", "turns", "flip", "mode"), &C::paste,
                                DEFVAL(0), DEFVAL(false), DEFVAL(0));
    godot::ClassDB::bind_method(D_METHOD("move", "layer", "a", "b", "offset", "turns", "flip"), &C::move, DEFVAL(0),
                                DEFVAL(false));
    godot::ClassDB::bind_method(D_METHOD("set_mirror", "axis", "plane2"), &C::set_mirror);
    godot::ClassDB::bind_method(D_METHOD("begin_step"), &C::begin_step);
    godot::ClassDB::bind_method(D_METHOD("end_step"), &C::end_step);
    godot::ClassDB::bind_method(D_METHOD("undo"), &C::undo);
    godot::ClassDB::bind_method(D_METHOD("redo"), &C::redo);
    godot::ClassDB::bind_method(D_METHOD("can_undo"), &C::can_undo);
    godot::ClassDB::bind_method(D_METHOD("can_redo"), &C::can_redo);
    godot::ClassDB::bind_method(D_METHOD("history_bytes"), &C::history_bytes);
    godot::ClassDB::bind_method(D_METHOD("take_dirty"), &C::take_dirty);
    godot::ClassDB::bind_method(D_METHOD("layer_bricks", "layer"), &C::layer_bricks);
    godot::ClassDB::bind_method(D_METHOD("mesh_brick", "layer", "brick", "factor"), &C::mesh_brick, DEFVAL(1));
    godot::ClassDB::bind_method(D_METHOD("pick", "layers", "origin", "dir", "max_metres"), &C::pick);
    godot::ClassDB::bind_method(D_METHOD("auto_boxes", "layer"), &C::auto_boxes);
}

// --- documents --------------------------------------------------------------

Variant WebspaceVoxelWorld::parse_source(const String& text) {
    const godot::CharString utf8 = text.utf8();
    const core::JsonValue doc = core::parse_voxspace(std::string_view(utf8.get_data(), size_t(utf8.length())));
    if (doc.kind != core::JsonValue::Kind::Map) return {};
    return to_variant(doc, 0);
}

String WebspaceVoxelWorld::dump_source(const Variant& doc) {
    return to_godot(core::dump_voxspace(to_json(doc, 0)));
}

// --- stamps -------------------------------------------------------------------

namespace {

bool stamp_of(const Dictionary& d, core::VoxStamp& s) {
    const Vector3i size = d.get("size", Vector3i());
    const PackedByteArray cells = d.get("cells", PackedByteArray());
    if (size.x <= 0 || size.y <= 0 || size.z <= 0 || int64_t(size.x) * size.y * size.z != cells.size()) return false;
    s.size = {size.x, size.y, size.z};
    s.cells.assign(cells.ptr(), cells.ptr() + cells.size());
    return true;
}

Dictionary stamp_dict(const core::VoxStamp& s) {
    Dictionary d;
    if (s.empty()) return d;
    PackedByteArray cells;
    cells.resize(static_cast<int64_t>(s.cells.size()));
    std::copy(s.cells.begin(), s.cells.end(), cells.ptrw());
    d["size"] = Vector3i(s.size[0], s.size[1], s.size[2]);
    d["cells"] = cells;
    return d;
}

}  // namespace

Dictionary WebspaceVoxelWorld::read_stamp(const PackedByteArray& vox) {
    core::VoxWorld file;
    core::VoxStamp s;
    if (!core::read_vox(std::span<const uint8_t>(vox.ptr(), size_t(vox.size())), file) ||
        !core::stamp_from_vox(file, s)) {
        return {};
    }
    Dictionary d = stamp_dict(s);
    godot::PackedColorArray palette;
    for (int i = 0; i < 255; ++i) {
        const auto& p = file.palette[size_t(i)];
        palette.push_back(godot::Color::from_rgba8(p[0], p[1], p[2], 255));
    }
    d["palette"] = palette;
    return d;
}

Dictionary WebspaceVoxelWorld::fit_stamp(const Dictionary& stamp, int64_t up, int64_t down,
                                         const PackedByteArray& map) {
    core::VoxStamp s;
    if (!stamp_of(stamp, s) || up < 1 || down < 1 || up > 16 || down > 16) return {};
    core::VoxStamp out = core::scale_stamp(s, int(up), int(down));
    if (map.size() == 256) {
        std::array<uint8_t, 256> m{};
        std::copy(map.ptr(), map.ptr() + 256, m.begin());
        core::map_stamp(out, m);
    }
    return stamp_dict(out);
}

// --- layers -------------------------------------------------------------------

String WebspaceVoxelWorld::add_layer(const Dictionary& entry, const PackedByteArray& vox) {
    core::VoxelLayer layer;
    std::string error;
    if (!core::layer_from_entry(to_json(entry, 0), layer, &error)) return to_godot(error);
    if (!vox.is_empty() && !core::load_vox_layer({vox.ptr(), static_cast<size_t>(vox.size())}, layer, &error)) {
        return to_godot(error);
    }
    std::lock_guard lock(mu_);
    world_.layers.push_back(std::move(layer));
    world_.clear_history();
    world_.mark_layer(static_cast<int>(world_.layers.size()) - 1);
    return {};
}

String WebspaceVoxelWorld::set_layer_entry(int64_t layer, const Dictionary& entry) {
    std::lock_guard lock(mu_);
    if (!valid(layer)) return "no such layer";
    core::VoxelLayer& L = world_.layers[size_t(layer)];
    core::VoxelLayer next;
    std::string error;
    if (!core::layer_from_entry(to_json(entry, 0), next, &error)) return to_godot(error);
    const bool moved = next.voxel != L.voxel || next.origin != L.origin;
    if (moved && L.count() > 0) return "a layer with cubes keeps its cube size and origin";
    L.name = next.name;
    L.voxel = next.voxel;
    L.origin = next.origin;
    L.bounds_lo = next.bounds_lo;
    L.bounds_size = next.bounds_size;
    L.material = next.material;
    L.collide = next.collide;
    world_.mark_layer(static_cast<int>(layer));
    return {};
}

void WebspaceVoxelWorld::remove_layer(int64_t layer) {
    std::lock_guard lock(mu_);
    if (!valid(layer)) return;
    world_.layers.erase(world_.layers.begin() + layer);
    world_.clear_history();
    world_.take_dirty();  // indexes moved: the editor remeshes from layer_bricks
}

int64_t WebspaceVoxelWorld::layer_count() const {
    std::lock_guard lock(mu_);
    return static_cast<int64_t>(world_.layers.size());
}

String WebspaceVoxelWorld::layer_name(int64_t layer) const {
    std::lock_guard lock(mu_);
    return valid(layer) ? to_godot(world_.layers[size_t(layer)].name) : String();
}

int64_t WebspaceVoxelWorld::layer_cubes(int64_t layer) const {
    std::lock_guard lock(mu_);
    return valid(layer) ? world_.layers[size_t(layer)].count() : 0;
}

double WebspaceVoxelWorld::layer_voxel(int64_t layer) const {
    std::lock_guard lock(mu_);
    return valid(layer) ? world_.layers[size_t(layer)].voxel : 0.0;
}

Vector3 WebspaceVoxelWorld::layer_origin(int64_t layer) const {
    std::lock_guard lock(mu_);
    if (!valid(layer)) return {};
    const auto& o = world_.layers[size_t(layer)].origin;
    return {float(o[0]), float(o[1]), float(o[2])};
}

Dictionary WebspaceVoxelWorld::layer_bounds(int64_t layer) const {
    std::lock_guard lock(mu_);
    Dictionary d;
    if (!valid(layer)) return d;
    d["lo"] = list3(world_.layers[size_t(layer)].bounds_lo_metres());
    d["hi"] = list3(world_.layers[size_t(layer)].bounds_hi_metres());
    return d;
}

bool WebspaceVoxelWorld::fit_bounds(int64_t layer) {
    std::lock_guard lock(mu_);
    return valid(layer) && world_.layers[size_t(layer)].fit_bounds();
}

PackedByteArray WebspaceVoxelWorld::write_layer(int64_t layer) const {
    std::vector<uint8_t> bytes;
    {
        std::lock_guard lock(mu_);
        if (!valid(layer)) return {};
        bytes = core::write_vox_layer(world_.layers[size_t(layer)]);
    }
    PackedByteArray out;
    out.resize(static_cast<int64_t>(bytes.size()));
    std::copy(bytes.begin(), bytes.end(), out.ptrw());
    return out;
}

godot::PackedColorArray WebspaceVoxelWorld::get_palette(int64_t layer) const {
    std::lock_guard lock(mu_);
    godot::PackedColorArray out;
    if (!valid(layer)) return out;
    for (int i = 0; i < 255; ++i) {
        const auto& p = world_.layers[size_t(layer)].palette[size_t(i)];
        out.push_back(godot::Color::from_rgba8(p[0], p[1], p[2], 255));
    }
    return out;
}

void WebspaceVoxelWorld::set_colour(int64_t layer, int64_t colour, const godot::Color& srgb) {
    std::lock_guard lock(mu_);
    if (!valid(layer) || colour < 1 || colour > 255) return;
    world_.layers[size_t(layer)].palette[size_t(colour - 1)] = {uint8_t(srgb.get_r8()), uint8_t(srgb.get_g8()),
                                                                uint8_t(srgb.get_b8()), 255};
    world_.mark_layer(static_cast<int>(layer));
}

int64_t WebspaceVoxelWorld::memory() const {
    std::lock_guard lock(mu_);
    size_t total = world_.history_bytes();
    for (const auto& L : world_.layers) total += L.memory();
    return static_cast<int64_t>(total);
}

godot::PackedInt64Array WebspaceVoxelWorld::colour_counts(int64_t layer) const {
    std::lock_guard lock(mu_);
    godot::PackedInt64Array out;
    out.resize(256);
    const std::array<int64_t, 256> n = world_.colour_counts(int(layer));
    for (int i = 0; i < 256; ++i) out.set(i, n[size_t(i)]);
    return out;
}

Dictionary WebspaceVoxelWorld::layer_extent(int64_t layer) const {
    std::lock_guard lock(mu_);
    Dictionary d;
    core::Cell lo{}, hi{};
    if (!valid(layer) || !world_.layers[size_t(layer)].extent(lo, hi)) return d;
    d["lo"] = Vector3i(lo[0], lo[1], lo[2]);
    // Inclusive, like every other cell box here (core's extent is [lo, hi)).
    d["hi"] = Vector3i(hi[0] - 1, hi[1] - 1, hi[2] - 1);
    return d;
}

// --- edits ----------------------------------------------------------------------

int64_t WebspaceVoxelWorld::get_cell(int64_t layer, const Vector3i& cell) const {
    std::lock_guard lock(mu_);
    return valid(layer) ? world_.layers[size_t(layer)].at(cell_of(cell)) : 0;
}

int64_t WebspaceVoxelWorld::set_cell(int64_t layer, const Vector3i& cell, int64_t colour, int64_t mode) {
    std::lock_guard lock(mu_);
    return world_.set(int(layer), cell_of(cell), colour_of(colour), mode_of(mode));
}

int64_t WebspaceVoxelWorld::box(int64_t layer, const Vector3i& a, const Vector3i& b, int64_t colour, int64_t mode,
                                bool hollow) {
    std::lock_guard lock(mu_);
    return world_.box(int(layer), cell_of(a), cell_of(b), colour_of(colour), mode_of(mode), hollow);
}

int64_t WebspaceVoxelWorld::line(int64_t layer, const Vector3i& a, const Vector3i& b, int64_t colour, int64_t mode) {
    std::lock_guard lock(mu_);
    return world_.line(int(layer), cell_of(a), cell_of(b), colour_of(colour), mode_of(mode));
}

int64_t WebspaceVoxelWorld::sphere(int64_t layer, const Vector3i& centre, double radius, int64_t colour, int64_t mode,
                                   bool dome) {
    std::lock_guard lock(mu_);
    return world_.sphere(int(layer), cell_of(centre), radius, colour_of(colour), mode_of(mode), dome);
}

int64_t WebspaceVoxelWorld::fill(int64_t layer, const Vector3i& start, int64_t axis, int64_t colour) {
    std::lock_guard lock(mu_);
    return world_.fill(int(layer), cell_of(start), int(axis), colour_of(colour));
}

int64_t WebspaceVoxelWorld::replace_colour(int64_t layer, const Vector3i& a, const Vector3i& b, int64_t from,
                                           int64_t to) {
    std::lock_guard lock(mu_);
    return world_.replace(int(layer), cell_of(a), cell_of(b), colour_of(from), colour_of(to));
}

int64_t WebspaceVoxelWorld::extrude(int64_t layer, const Vector3i& start, const Vector3i& normal, int64_t distance) {
    std::lock_guard lock(mu_);
    return world_.extrude(int(layer), cell_of(start), cell_of(normal), int(std::clamp<int64_t>(distance, -1024, 1024)));
}

Dictionary WebspaceVoxelWorld::copy(int64_t layer, const Vector3i& a, const Vector3i& b) const {
    core::VoxStamp s;
    {
        std::lock_guard lock(mu_);
        s = world_.copy(int(layer), cell_of(a), cell_of(b));
    }
    return stamp_dict(s);
}

int64_t WebspaceVoxelWorld::paste(int64_t layer, const Dictionary& stamp, const Vector3i& at, int64_t turns, bool flip,
                                  int64_t mode) {
    core::VoxStamp s;
    if (!stamp_of(stamp, s)) return -1;
    const core::VoxStamp turned = core::turn_stamp(s, int(turns), flip);
    std::lock_guard lock(mu_);
    return world_.paste(int(layer), turned, cell_of(at), mode_of(mode));
}

int64_t WebspaceVoxelWorld::move(int64_t layer, const Vector3i& a, const Vector3i& b, const Vector3i& offset,
                                 int64_t turns, bool flip) {
    std::lock_guard lock(mu_);
    return world_.move(int(layer), cell_of(a), cell_of(b), cell_of(offset), int(turns), flip);
}

void WebspaceVoxelWorld::set_mirror(int64_t axis, int64_t plane2) {
    std::lock_guard lock(mu_);
    world_.set_mirror(int(axis), int(plane2));
}

void WebspaceVoxelWorld::begin_step() {
    std::lock_guard lock(mu_);
    world_.begin_step();
}

void WebspaceVoxelWorld::end_step() {
    std::lock_guard lock(mu_);
    world_.end_step();
}

bool WebspaceVoxelWorld::undo() {
    std::lock_guard lock(mu_);
    return world_.undo();
}

bool WebspaceVoxelWorld::redo() {
    std::lock_guard lock(mu_);
    return world_.redo();
}

bool WebspaceVoxelWorld::can_undo() const {
    std::lock_guard lock(mu_);
    return world_.undo_steps() > 0;
}

bool WebspaceVoxelWorld::can_redo() const {
    std::lock_guard lock(mu_);
    return world_.redo_steps() > 0;
}

int64_t WebspaceVoxelWorld::history_bytes() const {
    std::lock_guard lock(mu_);
    return static_cast<int64_t>(world_.history_bytes());
}

// --- meshing ----------------------------------------------------------------------

PackedInt32Array WebspaceVoxelWorld::take_dirty() {
    std::vector<core::BrickRef> refs;
    {
        std::lock_guard lock(mu_);
        refs = world_.take_dirty();
    }
    PackedInt32Array out;
    out.resize(static_cast<int64_t>(refs.size() * 4));
    int32_t* p = out.ptrw();
    for (const core::BrickRef& r : refs) {
        *p++ = r.layer;
        *p++ = r.brick[0];
        *p++ = r.brick[1];
        *p++ = r.brick[2];
    }
    return out;
}

PackedInt32Array WebspaceVoxelWorld::layer_bricks(int64_t layer) const {
    std::vector<core::Cell> bricks;
    {
        std::lock_guard lock(mu_);
        if (!valid(layer)) return {};
        for (const auto& [key, b] : world_.layers[size_t(layer)].bricks()) bricks.push_back(core::brick_of_key(key));
    }
    std::sort(bricks.begin(), bricks.end());
    PackedInt32Array out;
    out.resize(static_cast<int64_t>(bricks.size() * 3));
    int32_t* p = out.ptrw();
    for (const core::Cell& b : bricks) {
        *p++ = b[0];
        *p++ = b[1];
        *p++ = b[2];
    }
    return out;
}

Dictionary WebspaceVoxelWorld::mesh_brick(int64_t layer, const Vector3i& brick, int64_t factor) const {
    // Copy under the lock (a few kilobytes), mesh outside it.
    core::BrickPatch patch;
    std::array<std::array<float, 3>, 256> palette{};
    std::array<core::VoxMaterial, 256> material{};
    double voxel = 0.25;
    std::array<double, 3> origin{};
    {
        std::lock_guard lock(mu_);
        if (!valid(layer)) return {};
        const core::VoxelLayer& L = world_.layers[size_t(layer)];
        patch = core::brick_patch(L, cell_of(brick), factor == 2 ? 2 : 1);
        palette = L.linear_palette();
        material = L.material;
        voxel = L.voxel;
        origin = L.origin;
    }
    const core::BrickMeshes m = core::mesh_patch(patch, palette, material, voxel);
    const double side = voxel * patch.factor * core::kBrickSide;
    Dictionary d;
    d["solid"] = canvas_mesh_arrays(m.solid);
    d["glow"] = canvas_mesh_arrays(m.glow);
    d["water"] = canvas_mesh_arrays(m.water);
    d["origin"] = Vector3(float(origin[0] + side * brick.x), float(origin[1] + side * brick.y),
                          float(origin[2] + side * brick.z));
    return d;
}

Dictionary WebspaceVoxelWorld::pick(const PackedInt32Array& layers, const Vector3& origin, const Vector3& dir,
                                    double max_metres) const {
    std::lock_guard lock(mu_);
    core::VoxelHit best;
    int64_t best_layer = -1;
    for (int64_t i = 0; i < layers.size(); ++i) {
        const int64_t l = layers[i];
        if (!valid(l)) continue;
        const core::VoxelHit h = core::pick_layer(world_.layers[size_t(l)], {origin.x, origin.y, origin.z},
                                                  {dir.x, dir.y, dir.z}, best.hit ? best.distance : max_metres);
        if (h.hit && (!best.hit || h.distance < best.distance)) {
            best = h;
            best_layer = l;
        }
    }
    Dictionary d;
    d["hit"] = best.hit;
    if (best.hit) {
        d["layer"] = best_layer;
        d["cell"] = Vector3i(best.cell[0], best.cell[1], best.cell[2]);
        d["normal"] = Vector3i(best.normal[0], best.normal[1], best.normal[2]);
        d["distance"] = best.distance;
    }
    return d;
}

godot::PackedFloat32Array WebspaceVoxelWorld::auto_boxes(int64_t layer) const {
    std::vector<std::pair<core::Cell, core::Cell>> boxes;
    double voxel = 0.25;
    std::array<double, 3> origin{};
    {
        std::lock_guard lock(mu_);
        if (!valid(layer)) return {};
        const core::VoxelLayer& L = world_.layers[size_t(layer)];
        boxes = core::layer_auto_boxes(L);
        voxel = L.voxel;
        origin = L.origin;
    }
    godot::PackedFloat32Array out;
    out.resize(static_cast<int64_t>(boxes.size() * 6));
    float* p = out.ptrw();
    for (const auto& [lo, hi] : boxes) {
        for (int k = 0; k < 3; ++k) *p++ = float(origin[size_t(k)] + voxel * (lo[size_t(k)] + hi[size_t(k)]) / 2.0);
        for (int k = 0; k < 3; ++k) *p++ = float(voxel * (hi[size_t(k)] - lo[size_t(k)]));
    }
    return out;
}

}  // namespace webspace
