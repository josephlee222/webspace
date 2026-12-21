// The editor core (0.4.0 M23-A): sources the voxel kit wrote load and save
// byte for byte, edits and undo, brick meshes and colliders.

#include <algorithm>
#include <array>
#include <catch2/catch_test_macros.hpp>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "webspace/core/voxedit.hpp"

using namespace webspace::core;

namespace {

std::vector<uint8_t> read_path(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

std::string text_of(const std::vector<uint8_t>& b) {
    return {b.begin(), b.end()};
}

const std::string kData = std::string(WEBSPACE_TESTDATA) + "/voxedit/";
const std::string kSamples = std::string(WEBSPACE_TESTDATA) + "/../../../../../samples/";
const std::string kTemplates = std::string(WEBSPACE_TESTDATA) + "/../../../../creator/templates/";

// Loads a source's layers, then checks voxspace.json and every layer file
// save back to the same bytes.
std::vector<VoxelLayer> round_trip(const std::string& folder) {
    const std::string text = text_of(read_path(folder + "voxspace.json"));
    REQUIRE(!text.empty());
    const JsonValue doc = parse_voxspace(text);
    REQUIRE(doc.kind == JsonValue::Kind::Map);
    CHECK(dump_voxspace(doc) == text);
    std::vector<VoxelLayer> out;
    const JsonValue* layers = json_get(doc, "layers");
    REQUIRE(layers != nullptr);
    for (const JsonValue& entry : layers->items) {
        VoxelLayer layer;
        std::string error;
        REQUIRE(layer_from_entry(entry, layer, &error));
        const std::vector<uint8_t> bytes = read_path(folder + json_get(entry, "file")->text);
        REQUIRE(!bytes.empty());
        REQUIRE(load_vox_layer(bytes, layer, &error));
        INFO(layer.name);
        CHECK(!layer.fit_bounds());  // the kit's bounds already hold every cube
        const std::vector<uint8_t> again = write_vox_layer(layer);
        CHECK(again.size() == bytes.size());
        CHECK(again == bytes);
        out.push_back(std::move(layer));
    }
    return out;
}

VoxelWorld one_layer_world() {
    VoxelWorld w;
    VoxelLayer L;
    L.name = "ground";
    L.voxel = 0.25;
    REQUIRE(L.set_bounds({-8.0, 0.0, -8.0}, {8.0, 4.0, 8.0}));
    for (int i = 0; i < 255; ++i) L.palette[size_t(i)] = {uint8_t(i), 128, 64, 255};
    w.layers.push_back(std::move(L));
    return w;
}

double area(const CanvasMesh& m) {
    double total = 0.0;
    for (size_t t = 0; t + 2 < m.idx.size(); t += 3) {
        const float* a = &m.pos[3 * m.idx[t]];
        const float* b = &m.pos[3 * m.idx[t + 1]];
        const float* c = &m.pos[3 * m.idx[t + 2]];
        const double u[3] = {b[0] - a[0], b[1] - a[1], b[2] - a[2]};
        const double v[3] = {c[0] - a[0], c[1] - a[1], c[2] - a[2]};
        const double x = u[1] * v[2] - u[2] * v[1], y = u[2] * v[0] - u[0] * v[2], z = u[0] * v[1] - u[1] * v[0];
        total += 0.5 * std::sqrt(x * x + y * y + z * z);
    }
    return total;
}

}  // namespace

TEST_CASE("voxspace.json comes back as the kit writes it", "[voxedit]") {
    const JsonValue cases = parse_voxspace(text_of(read_path(kData + "format.json")));
    const JsonValue* list = json_get(cases, "cases");
    REQUIRE(list != nullptr);
    REQUIRE(list->items.size() == 3);
    for (const JsonValue& c : list->items) {
        const JsonValue doc = parse_voxspace(c.text);
        REQUIRE(doc.kind == JsonValue::Kind::Map);
        CHECK(dump_voxspace(doc) == c.text);
    }
}

TEST_CASE("Python float repr", "[voxedit]") {
    CHECK(python_float_repr(1.0) == "1.0");
    CHECK(python_float_repr(0.1) == "0.1");
    CHECK(python_float_repr(1e-5) == "1e-05");
    CHECK(python_float_repr(0.0001) == "0.0001");
    CHECK(python_float_repr(1.5e16) == "1.5e+16");
    CHECK(python_float_repr(1e16) == "1e+16");
    CHECK(python_float_repr(9999999999999998.0) == "9999999999999998.0");
    CHECK(python_float_repr(-0.0) == "-0.0");
    CHECK(python_float_repr(-2.5e-7) == "-2.5e-07");
    CHECK(python_float_repr(123456.789) == "123456.789");
    CHECK(python_float_repr(1e100) == "1e+100");
}

TEST_CASE("the starter template loads and saves byte for byte", "[voxedit]") {
    const auto layers = round_trip(kSamples + "starter/");
    REQUIRE(layers.size() == 2);
    CHECK(layers[0].name == "world");
    CHECK(layers[0].count() > 1000);
    CHECK(layers[0].material[15] == VoxMaterial::Glow);
    CHECK(layers[0].material[14] == VoxMaterial::Water);
    CHECK(!layers[1].collide);
}

TEST_CASE("the editor's start templates load and save byte for byte", "[voxedit]") {
    for (const char* name : {"lawn", "garden", "island", "room"}) {
        INFO(name);
        const auto layers = round_trip(kTemplates + name + "/");
        CHECK(!layers.empty());
        for (const VoxelLayer& layer : layers) CHECK(layer.count() > 0);
    }
}

TEST_CASE("layers past the .vox model limit, off the origin, save byte for byte", "[voxedit]") {
    const auto layers = round_trip(kData + "wide/");
    REQUIRE(layers.size() == 2);
    const JsonValue expected = parse_voxspace(text_of(read_path(kData + "wide.json")));
    for (const VoxelLayer& layer : layers) {
        INFO(layer.name);
        const JsonValue* want = json_get(expected, layer.name);
        REQUIRE(want != nullptr);
        CHECK(layer.count() == json_get(*want, "cubes")->whole);
        // The kit's colliders, box for box.
        const auto boxes = layer_auto_boxes(layer);
        const JsonValue* kit = json_get(*want, "boxes");
        REQUIRE(boxes.size() == kit->items.size());
        for (size_t i = 0; i < boxes.size(); ++i) {
            for (int k = 0; k < 3; ++k) {
                CHECK(boxes[i].first[size_t(k)] == kit->items[i].items[0].items[size_t(k)].whole);
                CHECK(boxes[i].second[size_t(k)] == kit->items[i].items[1].items[size_t(k)].whole);
            }
        }
    }
    CHECK(layers[0].bounds_size[0] > kVoxModelSide);
    CHECK(layers[0].bounds_size[2] > kVoxModelSide);
}

TEST_CASE("an edit, undone, saves the kit's bytes again", "[voxedit]") {
    const std::string folder = kData + "wide/";
    const JsonValue doc = parse_voxspace(text_of(read_path(folder + "voxspace.json")));
    VoxelWorld w;
    w.layers.emplace_back();
    REQUIRE(layer_from_entry(json_get(doc, "layers")->items[0], w.layers[0]));
    const auto bytes = read_path(folder + "voxels/ground.vox");
    REQUIRE(load_vox_layer(bytes, w.layers[0]));
    const int64_t before = w.layers[0].count();
    CHECK(w.box(0, {-10, 0, -10}, {10, 3, 10}, 2) > 0);
    CHECK(w.sphere(0, {40, 4, 40}, 3.5, 3) > 0);
    CHECK(write_vox_layer(w.layers[0]) != bytes);
    CHECK(w.undo());
    CHECK(w.undo());
    CHECK(w.layers[0].count() == before);
    CHECK(write_vox_layer(w.layers[0]) == bytes);
    CHECK(w.redo());
    CHECK(w.layers[0].count() > before);
}

TEST_CASE("bounds grow around new cubes in kit metres", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    VoxelLayer& L = w.layers[0];
    CHECK(L.bounds_lo == Cell{-32, 0, -32});
    CHECK(L.bounds_size == Cell{64, 16, 64});
    w.set(0, {40, 20, -40}, 1);
    CHECK(L.fit_bounds());
    CHECK(L.bounds_lo == Cell{-32, 0, -40});
    CHECK(L.bounds_size == Cell{73, 21, 72});
    CHECK(L.bounds_lo_metres() == std::array<double, 3>{-8.0, 0.0, -10.0});
    CHECK(L.bounds_hi_metres() == std::array<double, 3>{10.25, 5.25, 8.0});
    CHECK(!L.fit_bounds());
    // Not whole cubes from the origin: refused, as the kit does.
    VoxelLayer bad;
    bad.voxel = 0.25;
    CHECK(!bad.set_bounds({0.1, 0.0, 0.0}, {1.0, 1.0, 1.0}));
}

TEST_CASE("operations write cubes as the tools draw them", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    const VoxelLayer& L = w.layers[0];

    CHECK(w.box(0, {0, 0, 0}, {3, 2, 4}, 5) == 4 * 3 * 5);
    CHECK(w.box(0, {0, 0, 0}, {3, 2, 4}, 5) == 0);  // nothing changes
    CHECK(w.box(0, {0, 0, 0}, {5, 0, 5}, 6, EditMode::Empty) == 6 * 6 - 4 * 5);
    CHECK(w.box(0, {0, 0, 0}, {9, 9, 9}, 7, EditMode::Replace) == L.count());
    CHECK(L.at({1, 1, 1}) == 7);
    CHECK(L.at({0, 3, 0}) == 0);
    CHECK(w.box(0, {-20, 10, -20}, {-16, 14, -16}, 2, EditMode::Set, true) == 125 - 27);
    CHECK(L.at({-18, 12, -18}) == 0);

    w.clear_history();
    VoxelWorld v = one_layer_world();
    CHECK(v.line(0, {0, 0, 0}, {6, 3, 0}, 1) == 7);
    CHECK(v.layers[0].at({6, 3, 0}) == 1);
    CHECK(v.layers[0].at({3, 2, 0}) == 1);  // 1.5 rounds away from the start
    CHECK(v.sphere(0, {0, 10, 0}, 0.0, 2) == 1);
    CHECK(v.sphere(0, {20, 10, 20}, 2.0, 3) == 33);  // cube centres within 2
    CHECK(v.sphere(0, {-20, 10, 20}, 2.0, 3, EditMode::Set, true) == 13 + 9 + 1);
    CHECK(v.box(0, {0, 0, 0}, {kCellLimit, 0, 0}, 1) == -1);  // too far, refused
    CHECK(v.set(5, {0, 0, 0}, 1) == -1);                      // no such layer
}

TEST_CASE("flood fill keeps to a flat area and the bounds", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    const VoxelLayer& L = w.layers[0];
    w.box(0, {0, 0, 0}, {9, 0, 9}, 1);  // a floor
    w.box(0, {4, 0, 0}, {4, 0, 9}, 2);  // split by a line
    CHECK(w.fill(0, {1, 0, 1}, 1, 3) == 4 * 10);
    CHECK(L.at({0, 0, 9}) == 3);
    CHECK(L.at({5, 0, 0}) == 1);
    // Air fills the layer's plane within its bounds: 64 x 64 minus the floor.
    CHECK(w.fill(0, {-5, 0, -5}, 1, 4) == 64 * 64 - 100);
    CHECK(w.fill(0, {-5, 0, -5}, 1, 4) == 0);
    CHECK(w.fill(0, {-500, 0, 0}, 1, 4) == -1);  // air outside the bounds
}

TEST_CASE("extrude pushes and pulls a face", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    const VoxelLayer& L = w.layers[0];
    w.box(0, {0, 0, 0}, {2, 0, 2}, 1);
    CHECK(w.extrude(0, {1, 0, 1}, {0, 1, 0}, 3) == 27);
    CHECK(L.at({2, 3, 2}) == 1);
    CHECK(w.extrude(0, {1, 3, 1}, {0, 1, 0}, -2) == 18);
    CHECK(L.at({0, 2, 0}) == 0);
    CHECK(L.at({0, 1, 0}) == 1);
    CHECK(w.extrude(0, {1, 0, 1}, {0, 1, 0}, 1) == -1);  // covered: not a face
    CHECK(w.extrude(0, {1, 1, 1}, {1, 1, 0}, 1) == -1);  // not an axis
}

TEST_CASE("copy, turn and paste a selection", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    const VoxelLayer& L = w.layers[0];
    // An L shape: 3 east, 2 south.
    w.set(0, {0, 0, 0}, 1);
    w.set(0, {1, 0, 0}, 2);
    w.set(0, {2, 0, 0}, 3);
    w.set(0, {0, 0, 1}, 4);
    const VoxStamp s = w.copy(0, {0, 0, 0}, {2, 0, 1});
    CHECK(s.size == Cell{3, 1, 2});
    const VoxStamp t = turn_stamp(s, 1, false);
    CHECK(t.size == Cell{2, 1, 3});
    CHECK(t.at(1, 0, 2) == 3);  // east went south
    CHECK(t.at(1, 0, 0) == 1);
    CHECK(t.at(0, 0, 0) == 4);
    CHECK(turn_stamp(s, 4, false).cells == s.cells);
    CHECK(turn_stamp(s, -1, false).cells == turn_stamp(s, 3, false).cells);
    CHECK(turn_stamp(s, 0, true).at(0, 0, 0) == 3);
    CHECK(w.paste(0, t, {10, 0, 10}) == 4);
    CHECK(L.at({11, 0, 12}) == 3);
    CHECK(w.move(0, {10, 0, 10}, {11, 0, 12}, {0, 5, 0}) == 8);  // 4 erased, 4 placed
    CHECK(L.at({11, 5, 12}) == 3);
    CHECK(L.at({11, 0, 12}) == 0);
    CHECK(w.undo());
    CHECK(L.at({11, 0, 12}) == 3);  // the move was one step
}

TEST_CASE("the mirror repeats edits across its plane", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    const VoxelLayer& L = w.layers[0];
    w.set_mirror(0, 0);  // between cubes -1 and 0
    CHECK(w.set(0, {3, 0, 0}, 1) == 2);
    CHECK(L.at({-4, 0, 0}) == 1);
    w.set_mirror(2, 1);                  // through cube 0's centre
    CHECK(w.set(0, {0, 0, 0}, 2) == 1);  // on the plane: once
    CHECK(w.set(0, {0, 0, 2}, 2) == 2);
    CHECK(L.at({0, 0, -2}) == 2);
    w.set_mirror(-1, 0);
    CHECK(w.set(0, {5, 0, 5}, 2) == 1);
}

TEST_CASE("undo keeps 200 steps and steps can group", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    for (int i = 0; i < 250; ++i) w.set(0, {i % 60 - 30, i / 60, 0}, 1);
    CHECK(w.undo_steps() == kUndoSteps);
    CHECK(w.history_bytes() > 0);
    w.begin_step();
    for (int i = 0; i < 10; ++i) w.set(0, {i, 10, 10}, 2);
    w.end_step();
    CHECK(w.undo_steps() == kUndoSteps);
    CHECK(w.undo());
    CHECK(w.layers[0].at({5, 10, 10}) == 0);
    CHECK(w.redo_steps() == 1);
    w.set(0, {0, 12, 0}, 3);  // a new edit drops the redo
    CHECK(w.redo_steps() == 0);
    CHECK(!w.redo());
    // A no-change edit makes no step.
    const int steps = w.undo_steps();
    CHECK(w.set(0, {0, 12, 0}, 3) == 0);
    CHECK(w.undo_steps() == steps);
}

TEST_CASE("dirty bricks cover the neighbours an edit's faces reach", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    w.set(0, {5, 5, 5}, 1);  // inside brick 0
    auto dirty = w.take_dirty();
    REQUIRE(dirty.size() == 1);
    CHECK(dirty[0].brick == Cell{0, 0, 0});
    CHECK(w.take_dirty().empty());
    w.set(0, {0, 5, 15}, 1);  // on brick 0's -x and +z sides
    dirty = w.take_dirty();
    CHECK(dirty.size() == 4);
    CHECK(std::find(dirty.begin(), dirty.end(), BrickRef{0, {-1, 0, 1}}) != dirty.end());
    w.undo();
    CHECK(w.take_dirty().size() == 4);
}

TEST_CASE("a brick meshes like the canvas mesher and joins its neighbours", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    VoxelLayer& L = w.layers[0];
    L.material[9] = VoxMaterial::Water;
    L.material[10] = VoxMaterial::Glow;
    // A 3 x 2 x 3 block in one brick, as a canvas sees it.
    w.box(0, {1, 1, 1}, {3, 2, 3}, 4);
    const auto pal = L.linear_palette();
    const BrickMeshes m = mesh_patch(brick_patch(L, {0, 0, 0}), pal, L.material, L.voxel);
    VoxelCanvas c(16, 16, 16);
    for (int y = 1; y <= 2; ++y)
        for (int z = 1; z <= 3; ++z)
            for (int x = 1; x <= 3; ++x) c.set(x, y, z, 4);
    CanvasMeshOptions o;
    o.voxel = 0.25f;
    o.hide_bottom = false;
    o.chunk = 1 << 20;
    const CanvasMesh want = mesh_canvas(c, pal, o);
    CHECK(m.solid.triangles() == want.triangles());
    CHECK(m.solid.pos == want.pos);
    CHECK(m.glow.idx.empty());
    CHECK(m.water.idx.empty());

    // A slab across two bricks: the shared face is hidden, so the area is
    // the slab's outside (bottom row of the layer hidden).
    VoxelWorld v = one_layer_world();
    v.box(0, {10, 0, 0}, {21, 0, 3}, 4);
    double total = 0.0;
    for (const BrickRef& r : v.take_dirty()) {
        total += area(mesh_patch(brick_patch(v.layers[0], r.brick), pal, v.layers[0].material, 0.25).solid);
    }
    const double s = 0.25;
    CHECK(std::abs(total - (12 * 4 * s * s + 2 * (12 + 4) * s * s)) < 1e-6);

    // Water: stone behind it keeps its face, water hides its own against
    // stone (the two would fight in one plane).
    VoxelWorld u = one_layer_world();
    u.layers[0].material[9] = VoxMaterial::Water;
    u.layers[0].material[10] = VoxMaterial::Glow;
    u.set(0, {4, 4, 4}, 9);
    u.set(0, {5, 4, 4}, 4);
    u.set(0, {6, 4, 4}, 10);
    const BrickMeshes k = mesh_patch(brick_patch(u.layers[0], {0, 0, 0}), pal, u.layers[0].material, 0.25);
    CHECK(k.water.triangles() == 10);  // 5 faces: the stone side is stone's
    CHECK(k.solid.triangles() == 10);  // 5 faces: glow hides one, water none
    CHECK(k.glow.triangles() == 10);
}

TEST_CASE("the coarse copy halves a block", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    w.box(0, {0, 0, 0}, {7, 7, 7}, 4);
    const BrickPatch p = brick_patch(w.layers[0], {0, 0, 0}, 2);
    CHECK(!p.empty);
    CHECK(p.cells.at(1, 1, 1) == 4);
    CHECK(p.cells.at(4, 4, 4) == 4);
    CHECK(p.cells.at(5, 5, 5) == 0);
    const auto m = mesh_patch(p, w.layers[0].linear_palette(), w.layers[0].material, 0.25);
    CHECK(m.solid.triangles() == 10);  // a 4-cube block of 0.5 m cubes, bottom hidden
}

TEST_CASE("a brick remesh stays well inside a frame", "[voxedit][!benchmark]") {
    // The worst case: a 3D checker, every face showing.
    VoxelWorld w = one_layer_world();
    for (int y = 0; y < 16; ++y)
        for (int z = 0; z < 16; ++z)
            for (int x = 0; x < 16; ++x)
                if ((x + y + z) % 2 == 0) w.layers[0].put({x, y, z}, uint8_t(1 + (x % 5)));
    const auto pal = w.layers[0].linear_palette();
    const auto t0 = std::chrono::steady_clock::now();
    size_t tris = 0;
    for (int i = 0; i < 20; ++i) {
        tris += mesh_patch(brick_patch(w.layers[0], {0, 0, 0}), pal, w.layers[0].material, 0.25).solid.triangles();
    }
    const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count() / 20;
    WARN("worst-case brick remesh: " << ms << " ms, " << tris / 20 << " triangles");
    CHECK(tris > 0);
    CHECK(ms < 50.0);  // generous for Debug builds on CI; Release is a few ms
}

TEST_CASE("an empty layer file reads as no cubes with its palette", "[voxedit]") {
    VoxelLayer L;
    L.voxel = 0.5;
    REQUIRE(L.set_bounds({0, 0, 0}, {4, 4, 4}));
    L.palette[0] = {10, 20, 30, 255};
    const auto bytes = write_vox_layer(L);
    VoxelLayer back;
    back.voxel = 0.5;
    REQUIRE(back.set_bounds({0, 0, 0}, {4, 4, 4}));
    std::string error;
    REQUIRE(load_vox_layer(bytes, back, &error));
    CHECK(back.count() == 0);
    CHECK(back.palette[0] == std::array<uint8_t, 4>{10, 20, 30, 255});
    CHECK(write_vox_layer(back) == bytes);
}

TEST_CASE("picking finds the first cube and the face it entered", "[voxedit]") {
    VoxelWorld w = one_layer_world();   // 0.25 m cubes, origin 0
    w.box(0, {0, 0, 0}, {3, 0, 3}, 1);  // a floor slab at y 0..0.25 m
    w.set(0, {2, 1, 2}, 2);
    const VoxelLayer& L = w.layers[0];
    VoxelHit h = pick_layer(L, {0.6, 5.0, 0.6}, {0, -1, 0}, 20.0);
    REQUIRE(h.hit);
    CHECK(h.cell == Cell{2, 1, 2});
    CHECK(h.normal == Cell{0, 1, 0});
    CHECK(std::abs(h.distance - (5.0 - 0.5)) < 1e-9);
    h = pick_layer(L, {0.1, 5.0, 0.1}, {0, -1, 0}, 20.0);
    CHECK(h.cell == Cell{0, 0, 0});
    h = pick_layer(L, {-3.0, 0.1, 0.1}, {1, 0, 0}, 20.0);
    CHECK(h.cell == Cell{0, 0, 0});
    CHECK(h.normal == Cell{-1, 0, 0});
    CHECK(!pick_layer(L, {-3.0, 0.1, 0.1}, {1, 0, 0}, 2.0).hit);  // too short
    CHECK(!pick_layer(L, {0.1, 5.0, 0.1}, {0, 1, 0}, 20.0).hit);  // away from it
    // Negative cells and a slanted ray.
    w.set(0, {-9, 0, -9}, 3);
    h = pick_layer(L, {-2.125, 3.0, -2.125}, {-0.1, -1.0, -0.1}, 30.0);
    CHECK(!h.hit);
    h = pick_layer(L, {-2.125 + 0.3, 3.0, -2.125 + 0.3}, {-0.1, -1.0, -0.1}, 30.0);
    CHECK(h.hit);
    CHECK(h.cell == Cell{-9, 0, -9});
}

TEST_CASE("replacing a colour over a whole layer walks only its bricks", "[voxedit]") {
    VoxelWorld w = one_layer_world();
    w.box(0, {0, 0, 0}, {20, 1, 20}, 4);
    w.set(0, {-300, 5, 900}, 4);
    w.set(0, {3, 3, 3}, 6);
    const VoxelLayer& L = w.layers[0];
    auto counts = w.colour_counts(0);
    CHECK(counts[4] == 21 * 2 * 21 + 1);
    CHECK(counts[6] == 1);
    CHECK(counts[0] == 0);
    // A box far past kEditMaxCells is fine when recolouring cubes.
    const Cell lo{-kCellLimit + 1, -kCellLimit + 1, -kCellLimit + 1};
    const Cell hi{kCellLimit - 1, kCellLimit - 1, kCellLimit - 1};
    CHECK(w.replace(0, lo, hi, 4, 9) == 21 * 2 * 21 + 1);
    CHECK(L.at({-300, 5, 900}) == 9);
    CHECK(L.at({3, 3, 3}) == 6);
    CHECK(w.colour_counts(0)[9] == 21 * 2 * 21 + 1);
    // Inside a smaller box only.
    CHECK(w.replace(0, {0, 0, 0}, {1, 0, 1}, 9, 2) == 4);
    // Air still has the cell limit, and is one undo step.
    CHECK(w.replace(0, lo, hi, 0, 3) == -1);
    CHECK(w.undo());
    CHECK(L.at({0, 0, 0}) == 9);
    CHECK(w.undo());
    CHECK(L.at({-300, 5, 900}) == 4);
}

TEST_CASE("stamps read from .vox and scale to another cube size", "[voxedit]") {
    // The built-in bench: x stays, the file's z is up, its y runs along -z.
    const std::string stamps = kTemplates + "../stamps/";
    VoxWorld file;
    std::string error;
    REQUIRE(read_vox(read_path(stamps + "bench.vox"), file, &error));
    VoxStamp s;
    REQUIRE(stamp_from_vox(file, s));
    CHECK(s.size == Cell{file.size[0], file.size[2], file.size[1]});
    int64_t filled = 0;
    for (uint8_t c : s.cells) filled += c != 0;
    CHECK(filled > 0);
    CHECK_FALSE(stamp_from_vox(VoxWorld{}, s));

    VoxStamp one;
    one.size = {2, 1, 1};
    one.cells = {3, 0};
    const VoxStamp big = scale_stamp(one, 2, 1);
    CHECK(big.size == Cell{4, 2, 2});
    CHECK(big.at(1, 1, 1) == 3);
    CHECK(big.at(2, 0, 0) == 0);

    // Down: a block keeps its most common colour when a quarter is filled.
    VoxStamp block;
    block.size = {2, 2, 2};
    block.cells = {5, 5, 4, 0, 0, 0, 0, 0};
    VoxStamp small = scale_stamp(block, 1, 2);
    CHECK(small.size == Cell{1, 1, 1});
    CHECK(small.cells[0] == 5);
    block.cells = {0, 0, 4, 0, 0, 0, 0, 0};  // one of eight: dropped
    CHECK(scale_stamp(block, 1, 2).cells[0] == 0);
    VoxStamp odd;
    odd.size = {3, 1, 1};
    odd.cells = {1, 1, 2};
    CHECK(scale_stamp(odd, 1, 2).size == Cell{2, 1, 1});
    CHECK(scale_stamp(odd, 2, 2).empty());
    VoxStamp huge;
    huge.size = {200, 1, 1};
    huge.cells.assign(200, 1);
    CHECK(scale_stamp(huge, 2, 1).empty());  // past kStampMaxSide

    std::array<uint8_t, 256> map{};
    map[5] = 9;
    map[4] = 7;
    block.cells = {5, 0, 4, 0, 0, 0, 0, 0};
    map_stamp(block, map);
    CHECK(block.cells[0] == 9);
    CHECK(block.cells[1] == 0);
    CHECK(block.cells[2] == 7);
}

TEST_CASE("A canvas saved as a .vox reads back as the same canvas", "[voxedit]") {
    VoxelCanvas c(5, 4, 3);
    // Opposite corners fill the box, so the file's model is the canvas's size.
    c.set(0, 0, 0, 1);
    c.set(4, 3, 2, 2);
    c.set(2, 1, 0, 3);
    c.set(1, 2, 2, 1);
    const std::array<std::array<uint8_t, 3>, 3> palette{{{200, 10, 20}, {0, 255, 0}, {1, 2, 3}}};
    const std::vector<uint8_t> bytes = canvas_to_vox(c, palette);
    VoxWorld world;
    std::string error;
    REQUIRE(read_vox(bytes, world, &error));
    INFO(error);
    CHECK(world.palette[0] == std::array<uint8_t, 4>{200, 10, 20, 255});
    CHECK(world.palette[2] == std::array<uint8_t, 4>{1, 2, 3, 255});
    VoxelCanvas back;
    REQUIRE(vox_to_canvas(world, back));
    CHECK(back.size() == c.size());
    CHECK(back.cells() == c.cells());

    // An empty canvas is a file with no models (the kit's empty layer).
    const std::vector<uint8_t> empty = canvas_to_vox(VoxelCanvas(2, 2, 2), palette);
    CHECK(read_vox(empty, world, &error, true));
    CHECK(world.cells.empty());
}
