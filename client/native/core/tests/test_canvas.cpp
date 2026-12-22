// Build canvases in the app (0.4.0 M20-C): codecs, the canvas, the mesher
// against the voxel kit's output, coarsening, picking and .vox reading.

#include <yyjson.h>

#include <algorithm>
#include <array>
#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>
#include <chrono>
#include <cmath>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "webspace/core/canvas.hpp"
#include "webspace/proto/contract_generated.h"

using namespace webspace::core;

namespace {

std::vector<uint8_t> read_file(const std::string& name) {
    std::ifstream f(std::string(WEBSPACE_TESTDATA) + "/" + name, std::ios::binary);
    return {std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>()};
}

std::vector<uint8_t> unhex(const char* s) {
    std::vector<uint8_t> out;
    for (size_t i = 0; s[i] && s[i + 1]; i += 2) {
        auto nib = [](char c) { return c <= '9' ? c - '0' : c - 'a' + 10; };
        out.push_back(uint8_t(nib(s[i]) << 4 | nib(s[i + 1])));
    }
    return out;
}

float srgb_to_linear(int c) {
    const float v = float(c) / 255.0f;
    return v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f);
}

std::vector<std::array<float, 3>> palette_of(yyjson_val* list) {
    std::vector<std::array<float, 3>> out{{0, 0, 0}};
    size_t i, n;
    yyjson_val* v;
    yyjson_arr_foreach(list, i, n, v) {
        const std::string h = yyjson_get_str(v);
        std::array<float, 3> rgb{};
        for (int k = 0; k < 3; ++k) rgb[k] = srgb_to_linear(std::stoi(h.substr(1 + 2 * k, 2), nullptr, 16));
        out.push_back(rgb);
    }
    return out;
}

// A triangle as 3 vertices of (x, y, z, nx, ny, nz, r, g, b, u, v), rotated
// so its smallest vertex (by position, normal and UV) is first.
using Tri = std::array<float, 33>;
constexpr int kGeo[8] = {0, 1, 2, 3, 4, 5, 9, 10};  // everything but colour

std::array<long long, 24> geo_key(const Tri& t) {
    std::array<long long, 24> k{};
    for (int v = 0; v < 3; ++v) {
        for (int j = 0; j < 8; ++j) k[size_t(v * 8 + j)] = std::llround(t[size_t(v * 11 + kGeo[j])] * 1e4);
    }
    return k;
}

Tri canonical(Tri t) {
    auto vkey = [&](int v) {
        std::array<long long, 8> k{};
        for (int j = 0; j < 8; ++j) k[size_t(j)] = std::llround(t[size_t(v * 11 + kGeo[j])] * 1e4);
        return k;
    };
    int first = 0;
    for (int v = 1; v < 3; ++v) {
        if (vkey(v) < vkey(first)) first = v;
    }
    Tri out{};
    for (int v = 0; v < 3; ++v) {
        std::copy_n(t.begin() + ((first + v) % 3) * 11, 11, out.begin() + v * 11);
    }
    return out;
}

std::vector<Tri> sorted(std::vector<Tri> tris) {
    std::sort(tris.begin(), tris.end(), [](const Tri& a, const Tri& b) { return geo_key(a) < geo_key(b); });
    return tris;
}

std::vector<Tri> triangles_of(const CanvasMesh& m) {
    std::vector<Tri> out;
    for (size_t t = 0; t < m.idx.size(); t += 3) {
        Tri tri{};
        for (int v = 0; v < 3; ++v) {
            const uint32_t i = m.idx[t + size_t(v)];
            for (int k = 0; k < 3; ++k) {
                tri[size_t(v * 11 + k)] = m.pos[i * 3 + size_t(k)];
                tri[size_t(v * 11 + 3 + k)] = m.nrm[i * 3 + size_t(k)];
                tri[size_t(v * 11 + 6 + k)] = m.col[i * 3 + size_t(k)];
            }
            tri[size_t(v * 11 + 9)] = m.uv[i * 2];
            tri[size_t(v * 11 + 10)] = m.uv[i * 2 + 1];
        }
        out.push_back(canonical(tri));
    }
    return sorted(out);
}

struct Fixtures {
    yyjson_doc* doc = nullptr;
    std::vector<uint8_t> bytes;
    Fixtures() {
        bytes = read_file("canvas_mesh.json");
        doc = yyjson_read(reinterpret_cast<const char*>(bytes.data()), bytes.size(), 0);
    }
    ~Fixtures() { yyjson_doc_free(doc); }
    yyjson_val* root() const { return yyjson_doc_get_root(doc); }
};

VoxelCanvas canvas_of(yyjson_val* c) {
    yyjson_val* size = yyjson_obj_get(c, "size");
    VoxelCanvas canvas(int(yyjson_get_int(yyjson_arr_get(size, 0))), int(yyjson_get_int(yyjson_arr_get(size, 1))),
                       int(yyjson_get_int(yyjson_arr_get(size, 2))));
    REQUIRE(canvas.set_rle(unhex(yyjson_get_str(yyjson_obj_get(c, "cells")))));
    return canvas;
}

}  // namespace

TEST_CASE("Canvas edits and cells pack as the room packs them", "[canvas]") {
    const std::vector<CanvasEdit> edits{{0, 3}, {513, 0}, {65535, 63}};
    const auto packed = encode_canvas_edits(edits);
    REQUIRE(packed == std::vector<uint8_t>{0, 0, 3, 1, 2, 0, 255, 255, 63});
    std::vector<CanvasEdit> back;
    REQUIRE(decode_canvas_edits(packed, back));
    REQUIRE(back == edits);
    REQUIRE_FALSE(decode_canvas_edits(std::vector<uint8_t>{1, 2}, back));
    REQUIRE_FALSE(decode_canvas_edits(std::vector<uint8_t>(3 * (webspace::contract::kMaxBuildEdits + 1)), back));

    std::vector<uint8_t> cells(600, 0);
    cells[5] = 7;
    const auto rle = encode_canvas_cells(cells);
    // 5 empty, 1 of colour 7, then 594 empty in runs of at most 256.
    REQUIRE(rle == std::vector<uint8_t>{4, 0, 0, 7, 255, 0, 255, 0, 81, 0});
    std::vector<uint8_t> out;
    REQUIRE(decode_canvas_cells(rle, cells.size(), out));
    REQUIRE(out == cells);
    REQUIRE_FALSE(decode_canvas_cells(rle, cells.size() - 1, out));
    REQUIRE_FALSE(decode_canvas_cells(rle, cells.size() + 1, out));
    REQUIRE_FALSE(decode_canvas_cells(std::vector<uint8_t>{1}, 2, out));
}

TEST_CASE("A canvas numbers cells like the room and reports the regions an edit touches", "[canvas]") {
    VoxelCanvas c;
    REQUIRE_FALSE(c.resize(0, 4, 4));
    REQUIRE_FALSE(c.resize(33, 4, 4));
    REQUIRE(c.resize(20, 10, 16));
    REQUIRE(c.cells_count() == 3200);
    REQUIRE(c.index(1, 2, 3) == 1 + 20 * (3 + 16 * 2));
    REQUIRE(c.regions(0) == 3);
    REQUIRE(c.regions(1) == 2);
    REQUIRE(c.region_count() == 12);

    std::vector<int> touched;
    c.apply(std::vector<CanvasEdit>{{uint16_t(c.index(3, 3, 3)), 2}}, &touched);
    REQUIRE(touched == std::vector<int>{0});
    REQUIRE(c.at(3, 3, 3) == 2);
    REQUIRE(c.count() == 1);
    // A cell on a region's edge reshapes the neighbour's corner shading too.
    touched.clear();
    c.apply(std::vector<CanvasEdit>{{uint16_t(c.index(7, 0, 0)), 1}}, &touched);
    std::sort(touched.begin(), touched.end());
    REQUIRE(touched == std::vector<int>{c.region_id(0, 0, 0), c.region_id(1, 0, 0)});
    // No change, out of range: nothing to redo.
    touched.clear();
    c.apply(std::vector<CanvasEdit>{{uint16_t(c.index(7, 0, 0)), 1}, {60000, 1}}, &touched);
    REQUIRE(touched.empty());
    REQUIRE(c.at(-1, 0, 0) == 0);
}

TEST_CASE("The mesher makes the voxel kit's triangles", "[canvas]") {
    Fixtures fx;
    REQUIRE(fx.doc != nullptr);
    const auto palette = palette_of(yyjson_obj_get(fx.root(), "palette"));
    size_t i, n;
    yyjson_val* c;
    int cases = 0;
    yyjson_arr_foreach(yyjson_obj_get(fx.root(), "cases"), i, n, c) {
        const std::string name = yyjson_get_str(yyjson_obj_get(c, "name"));
        INFO(name);
        const VoxelCanvas canvas = canvas_of(c);
        CanvasMeshOptions opt;
        opt.voxel = float(yyjson_get_real(yyjson_obj_get(c, "voxel")));
        const auto got = triangles_of(mesh_canvas(canvas, palette, opt));

        std::vector<Tri> want;
        size_t ti, tn;
        yyjson_val* t;
        yyjson_arr_foreach(yyjson_obj_get(c, "triangles"), ti, tn, t) {
            Tri tri{};
            for (size_t k = 0; k < 33; ++k) tri[k] = float(yyjson_get_num(yyjson_arr_get(t, k)));
            want.push_back(tri);
        }
        want = sorted(want);
        REQUIRE(got.size() == want.size());
        for (size_t k = 0; k < got.size(); ++k) {
            INFO("triangle " << k);
            REQUIRE(geo_key(got[k]) == geo_key(want[k]));
            for (size_t j = 0; j < 33; ++j) REQUIRE(got[k][j] == Catch::Approx(want[k][j]).margin(2e-4));
        }
        ++cases;
    }
    REQUIRE(cases == 4);
}

TEST_CASE("Meshing by regions covers the same faces as meshing at once", "[canvas]") {
    Fixtures fx;
    const auto palette = palette_of(yyjson_obj_get(fx.root(), "palette"));
    // The 12-wide slab spans two regions along x.
    yyjson_val* slab = yyjson_arr_get(yyjson_obj_get(fx.root(), "cases"), 2);
    REQUIRE(std::string(yyjson_get_str(yyjson_obj_get(slab, "name"))) == "slab");
    const VoxelCanvas canvas = canvas_of(slab);
    CanvasMeshOptions whole;
    const auto all = mesh_canvas(canvas, palette, whole);
    float area_all = 0, area_parts = 0;
    auto area = [](const CanvasMesh& m) {
        float a = 0;
        for (size_t t = 0; t < m.idx.size(); t += 3) {
            const float* p0 = &m.pos[m.idx[t] * 3];
            const float* p1 = &m.pos[m.idx[t + 1] * 3];
            const float* p2 = &m.pos[m.idx[t + 2] * 3];
            const float u[3] = {p1[0] - p0[0], p1[1] - p0[1], p1[2] - p0[2]};
            const float v[3] = {p2[0] - p0[0], p2[1] - p0[1], p2[2] - p0[2]};
            const float cx = u[1] * v[2] - u[2] * v[1], cy = u[2] * v[0] - u[0] * v[2], cz = u[0] * v[1] - u[1] * v[0];
            a += 0.5f * std::sqrt(cx * cx + cy * cy + cz * cz);
        }
        return a;
    };
    area_all = area(all);
    size_t tris = 0;
    for (int rz = 0; rz < canvas.regions(2); ++rz) {
        for (int rx = 0; rx < canvas.regions(0); ++rx) {
            CanvasMeshOptions part;
            part.lo = {rx * kCanvasBlock, 0, rz * kCanvasBlock};
            part.hi = {(rx + 1) * kCanvasBlock, kCanvasBlock, (rz + 1) * kCanvasBlock};
            const auto m = mesh_canvas(canvas, palette, part);
            area_parts += area(m);
            tris += m.triangles();
        }
    }
    REQUIRE(area_parts == Catch::Approx(area_all));
    // Quads already stop at region borders along x and z, so nothing is split.
    REQUIRE(tris == all.triangles());
}

TEST_CASE("Remeshing a region after an edit stays well inside a frame", "[canvas]") {
    // A full 32 x 8 x 32 build of mixed colours, then one region again
    // (the app's per-edit work); the target is under 2 ms on a phone.
    VoxelCanvas canvas(32, 8, 32);
    for (int y = 0; y < 8; ++y) {
        for (int z = 0; z < 32; ++z) {
            for (int x = 0; x < 32; ++x) {
                if (((x * 7 + y * 13 + z * 5) % 11) < 6) canvas.set(x, y, z, uint8_t(1 + (x + z) % 5));
            }
        }
    }
    const std::vector<std::array<float, 3>> palette(7, {0.5f, 0.5f, 0.5f});
    CanvasMeshOptions region;
    region.lo = {8, 0, 8};
    region.hi = {16, 8, 16};
    const auto t0 = std::chrono::steady_clock::now();
    size_t tris = 0;
    for (int k = 0; k < 20; ++k) tris += mesh_canvas(canvas, palette, region).triangles();
    const double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t0).count() / 20;
    INFO("region remesh " << ms << " ms, " << tris / 20 << " triangles");
    REQUIRE(tris > 0);
    REQUIRE(ms < 5.0);  // generous for debug builds on shared CI machines
}

TEST_CASE("Coarsening keeps the shape with the common colour", "[canvas]") {
    VoxelCanvas c(4, 2, 3);
    c.set(0, 0, 0, 2);
    c.set(1, 0, 0, 2);
    c.set(0, 1, 0, 5);
    c.set(3, 0, 2, 4);  // alone in its coarse cell
    const VoxelCanvas far = coarsen(c, 2, 2);
    REQUIRE(far.size() == std::array<int, 3>{2, 1, 2});
    REQUIRE(far.at(0, 0, 0) == 2);
    REQUIRE(far.at(1, 0, 1) == 0);
    REQUIRE(coarsen(c, 2, 1).at(1, 0, 1) == 4);
}

TEST_CASE("Picking finds the block under the cursor, its face and the floor", "[canvas]") {
    VoxelCanvas c(8, 8, 8);
    c.set(4, 0, 4, 1);
    c.set(4, 1, 4, 1);
    // Straight down onto the stack: the top face of (4, 1, 4).
    auto hit = pick_canvas(c, {4.5f, 20.0f, 4.5f}, {0, -1, 0}, 50);
    REQUIRE(hit.hit);
    REQUIRE_FALSE(hit.floor);
    REQUIRE(hit.cell == std::array<int, 3>{4, 1, 4});
    REQUIRE(hit.normal == std::array<int, 3>{0, 1, 0});
    REQUIRE(hit.place == std::array<int, 3>{4, 2, 4});
    REQUIRE(hit.place_inside);
    REQUIRE(hit.distance == Catch::Approx(18.0f));
    // From the side, at an angle: the west face.
    hit = pick_canvas(c, {-3.0f, 1.5f, 4.5f}, {1, -0.1f, 0}, 50);
    REQUIRE(hit.hit);
    REQUIRE(hit.normal == std::array<int, 3>{-1, 0, 0});
    REQUIRE(hit.place == std::array<int, 3>{3, hit.cell[1], 4});
    // An empty spot: the floor cell, a new block goes at y 0.
    hit = pick_canvas(c, {1.5f, 5.0f, 1.5f}, {0.05f, -1, 0.05f}, 50);
    REQUIRE(hit.hit);
    REQUIRE(hit.floor);
    REQUIRE(hit.place == std::array<int, 3>{1, 0, 1});
    // Missing the canvas, or too short.
    REQUIRE_FALSE(pick_canvas(c, {-5, 5, -5}, {-1, 0, 0}, 50).hit);
    REQUIRE_FALSE(pick_canvas(c, {4.5f, 20.0f, 4.5f}, {0, -1, 0}, 10).hit);
    // A block on the top layer: place is outside the canvas.
    c.set(0, 7, 0, 3);
    hit = pick_canvas(c, {0.5f, 12.0f, 0.5f}, {0, -1, 0}, 50);
    REQUIRE(hit.cell == std::array<int, 3>{0, 7, 0});
    REQUIRE_FALSE(hit.place_inside);
}

TEST_CASE("Blueprints read from the voxel kit's .vox files land in canvas axes", "[canvas]") {
    const auto data = read_file("canvas_hut.vox");
    REQUIRE(!data.empty());
    VoxWorld world;
    std::string error;
    REQUIRE(read_vox(data, world, &error));
    INFO(error);
    REQUIRE(world.corner == std::array<int, 3>{-2, 5, 0});
    REQUIRE(world.palette[0] == std::array<uint8_t, 4>{0xd9, 0xcf, 0xb8, 255});
    VoxelCanvas canvas;
    REQUIRE(vox_to_canvas(world, canvas));

    Fixtures fx;
    yyjson_val* hut = yyjson_obj_get(fx.root(), "hut_vox");
    const VoxelCanvas want = canvas_of(hut);
    REQUIRE(canvas.size() == want.size());
    REQUIRE(canvas.cells() == want.cells());

    // Broken files are refused, never read past their end.
    for (size_t cut : {size_t(4), size_t(30), data.size() - 200, data.size() - 1}) {
        REQUIRE_FALSE(read_vox(std::span(data).first(cut), world));
    }
    auto bad = data;
    bad[4] = 99;
    REQUIRE_FALSE(read_vox(bad, world, &error));
    REQUIRE(error.find("version") != std::string::npos);
    // Too big for a canvas.
    VoxWorld wide;
    wide.size = {40, 2, 2};
    wide.cells.assign(160, 1);
    REQUIRE_FALSE(vox_to_canvas(wide, canvas));
}

TEST_CASE("Key ids match the room's (base32 SHA-256, 12 characters)", "[canvas]") {
    REQUIRE(canvas_key_id("") == "4oymiquy7qob");
    REQUIRE(canvas_key_id("ed25519:abc") == "7vujgcyqzz36");
    REQUIRE(canvas_key_id("k") == "qjkmgknjfbip");
}

TEST_CASE("A blueprint outline lists the blocks still to build and the extras", "[canvas]") {
    VoxelCanvas canvas(3, 2, 2), blueprint(2, 1, 2);
    blueprint.set(0, 0, 0, 1);
    blueprint.set(1, 0, 0, 2);
    canvas.set(0, 0, 0, 1);  // matches
    canvas.set(1, 0, 0, 3);  // wrong colour: still to build
    canvas.set(2, 0, 0, 1);  // outside the blueprint: extra
    canvas.set(0, 1, 1, 4);  // above it: extra
    const auto d = ghost_diff(canvas, blueprint);
    REQUIRE(d ==
            std::vector<int>{canvas.index(1, 0, 0) * 2, canvas.index(2, 0, 0) * 2 + 1, canvas.index(0, 1, 1) * 2 + 1});
}
