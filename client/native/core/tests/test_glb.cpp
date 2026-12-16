// glb_decompress: EXT_meshopt_compression back to a plain GLB (plan M5.1).
// Test data is encoded with meshoptimizer's own encoder, so the decoder is
// checked against the reference implementation byte for byte.

#include <yyjson.h>

#include <catch2/catch_approx.hpp>
#include <catch2/catch_test_macros.hpp>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#include "meshoptimizer.h"
#include "webspace/core/glb.hpp"

using namespace webspace::core;

namespace {

void put32(std::vector<uint8_t>& v, uint32_t x) {
    for (int i = 0; i < 4; ++i) v.push_back(uint8_t(x >> (8 * i)));
}

std::vector<uint8_t> make_glb(std::string json, std::vector<uint8_t> bin) {
    while (json.size() % 4) json += ' ';
    while (bin.size() % 4) bin.push_back(0);
    std::vector<uint8_t> out;
    put32(out, 0x46546C67);
    put32(out, 2);
    put32(out, uint32_t(12 + 8 + json.size() + (bin.empty() ? 0 : 8 + bin.size())));
    put32(out, uint32_t(json.size()));
    put32(out, 0x4E4F534A);
    out.insert(out.end(), json.begin(), json.end());
    if (!bin.empty()) {
        put32(out, uint32_t(bin.size()));
        put32(out, 0x004E4942);
        out.insert(out.end(), bin.begin(), bin.end());
    }
    return out;
}

struct Parsed {
    yyjson_doc* doc = nullptr;
    std::vector<uint8_t> bin;
    ~Parsed() { yyjson_doc_free(doc); }
    yyjson_val* root() const { return yyjson_doc_get_root(doc); }
    // Bytes of bufferView i.
    std::vector<uint8_t> view(size_t i) const {
        yyjson_val* v = yyjson_arr_get(yyjson_obj_get(root(), "bufferViews"), i);
        const size_t off = yyjson_get_uint(yyjson_obj_get(v, "byteOffset"));
        const size_t len = yyjson_get_uint(yyjson_obj_get(v, "byteLength"));
        return {bin.begin() + off, bin.begin() + off + len};
    }
};

void parse(const std::vector<uint8_t>& glb, Parsed& p) {
    REQUIRE(glb.size() >= 20);
    uint32_t json_len;
    std::memcpy(&json_len, glb.data() + 12, 4);
    p.doc = yyjson_read(reinterpret_cast<const char*>(glb.data() + 20), json_len, 0);
    REQUIRE(p.doc);
    const size_t bin_at = 20 + json_len;
    if (bin_at + 8 <= glb.size()) {
        uint32_t bin_len;
        std::memcpy(&bin_len, glb.data() + bin_at, 4);
        p.bin.assign(glb.begin() + bin_at + 8, glb.begin() + bin_at + 8 + bin_len);
    }
}

bool has_name(yyjson_val* arr, const char* name) {
    size_t i, n;
    yyjson_val* v;
    yyjson_arr_foreach(arr, i, n, v) {
        if (yyjson_equals_str(v, name)) return true;
    }
    return false;
}

template <typename T>
std::vector<uint8_t> bytes_of(const std::vector<T>& v) {
    std::vector<uint8_t> b(v.size() * sizeof(T));
    std::memcpy(b.data(), v.data(), b.size());
    return b;
}

// A small mesh: positions (12-byte stride) and triangle indices (u16).
struct Mesh {
    std::vector<float> pos;
    std::vector<uint16_t> idx;
    Mesh() {
        for (int z = 0; z < 8; ++z) {
            for (int x = 0; x < 8; ++x) {
                pos.insert(pos.end(), {float(x), std::sin(float(x + z)) * 0.5f, float(z)});
            }
        }
        for (uint16_t z = 0; z < 7; ++z) {
            for (uint16_t x = 0; x < 7; ++x) {
                const uint16_t a = uint16_t(z * 8 + x);
                idx.insert(idx.end(),
                           {a, uint16_t(a + 8), uint16_t(a + 1), uint16_t(a + 1), uint16_t(a + 8), uint16_t(a + 9)});
            }
        }
    }
    size_t verts() const { return pos.size() / 3; }
};

// Encodes the mesh with meshopt plus one plain 5-byte view (like an image),
// the way gltfpack lays a file out: compressed data in buffer 0, a fallback
// buffer 1 that the compressed views claim to live in.
std::vector<uint8_t> packed_glb(const Mesh& m, std::vector<uint8_t>* image_out = nullptr) {
    std::vector<uint8_t> vb(meshopt_encodeVertexBufferBound(m.verts(), 12));
    vb.resize(meshopt_encodeVertexBuffer(vb.data(), vb.size(), m.pos.data(), m.verts(), 12));
    std::vector<uint8_t> ib(meshopt_encodeIndexBufferBound(m.idx.size(), m.verts()));
    std::vector<unsigned int> idx32(m.idx.begin(), m.idx.end());
    ib.resize(meshopt_encodeIndexBuffer(ib.data(), ib.size(), idx32.data(), idx32.size()));
    const std::vector<uint8_t> image = {'I', 'M', 'A', 'G', 'E'};
    if (image_out) *image_out = image;

    std::vector<uint8_t> bin = image;
    while (bin.size() % 4) bin.push_back(0);
    const size_t vb_at = bin.size();
    bin.insert(bin.end(), vb.begin(), vb.end());
    while (bin.size() % 4) bin.push_back(0);
    const size_t ib_at = bin.size();
    bin.insert(bin.end(), ib.begin(), ib.end());

    const size_t vlen = m.pos.size() * 4, ilen = m.idx.size() * 2;
    std::string json = R"({"asset":{"version":"2.0"},
      "extensionsUsed":["EXT_meshopt_compression","KHR_mesh_quantization","OMI_spawn_point"],
      "extensionsRequired":["EXT_meshopt_compression","KHR_mesh_quantization"],
      "buffers":[{"byteLength":)" +
                       std::to_string(bin.size()) + R"(},{"byteLength":)" + std::to_string(vlen + ilen) +
                       R"(,"extensions":{"EXT_meshopt_compression":{"fallback":true}}}],
      "bufferViews":[
        {"buffer":0,"byteOffset":0,"byteLength":5},
        {"buffer":1,"byteOffset":0,"byteLength":)" +
                       std::to_string(vlen) + R"(,"byteStride":12,
         "extensions":{"EXT_meshopt_compression":{"buffer":0,"byteOffset":)" +
                       std::to_string(vb_at) + R"(,"byteLength":)" + std::to_string(vb.size()) +
                       R"(,"byteStride":12,"mode":"ATTRIBUTES","count":)" + std::to_string(m.verts()) + R"(}}},
        {"buffer":1,"byteOffset":)" +
                       std::to_string(vlen) + R"(,"byteLength":)" + std::to_string(ilen) +
                       R"(,"extensions":{"EXT_meshopt_compression":{"buffer":0,"byteOffset":)" + std::to_string(ib_at) +
                       R"(,"byteLength":)" + std::to_string(ib.size()) +
                       R"(,"byteStride":2,"mode":"TRIANGLES","count":)" + std::to_string(m.idx.size()) + R"(}}}
      ],
      "nodes":[{"name":"spawn","extensions":{"OMI_spawn_point":{"title":"Lobby"}}}]})";
    return make_glb(json, bin);
}

}  // namespace

TEST_CASE("glb: meshopt views decode to the original bytes", "[glb]") {
    const Mesh m;
    std::vector<uint8_t> image;
    const auto glb = packed_glb(m, &image);
    REQUIRE(glb_uses_meshopt(glb));

    const GlbResult r = glb_decompress(glb);
    REQUIRE(r.ok);
    CHECK_FALSE(glb_uses_meshopt(r.bytes));
    Parsed p;
    parse(r.bytes, p);
    CHECK(p.view(0) == image);
    CHECK(p.view(1) == bytes_of(m.pos));
    CHECK(p.view(2) == bytes_of(m.idx));

    yyjson_val* views = yyjson_obj_get(p.root(), "bufferViews");
    size_t i, n;
    yyjson_val* v;
    yyjson_arr_foreach(views, i, n, v) {
        CHECK(yyjson_get_uint(yyjson_obj_get(v, "buffer")) == 0);
        CHECK(yyjson_get_uint(yyjson_obj_get(v, "byteOffset")) % 4 == 0);
        CHECK_FALSE(yyjson_obj_get(v, "extensions"));
    }
    CHECK(yyjson_get_uint(yyjson_obj_get(yyjson_arr_get(views, 1), "byteStride")) == 12);
    yyjson_val* buffers = yyjson_obj_get(p.root(), "buffers");
    REQUIRE(yyjson_arr_size(buffers) == 1);
    CHECK(yyjson_get_uint(yyjson_obj_get(yyjson_arr_get(buffers, 0), "byteLength")) == p.bin.size());

    // Other extensions and nodes are untouched.
    yyjson_val* used = yyjson_obj_get(p.root(), "extensionsUsed");
    CHECK_FALSE(has_name(used, "EXT_meshopt_compression"));
    CHECK(has_name(used, "KHR_mesh_quantization"));
    CHECK(has_name(used, "OMI_spawn_point"));
    CHECK_FALSE(yyjson_obj_get(p.root(), "extensionsRequired"));
    yyjson_val* node = yyjson_arr_get(yyjson_obj_get(p.root(), "nodes"), 0);
    CHECK(yyjson_equals_str(
        yyjson_obj_get(yyjson_obj_get(yyjson_obj_get(node, "extensions"), "OMI_spawn_point"), "title"), "Lobby"));
}

TEST_CASE("glb: octahedral and exponential filters", "[glb]") {
    // Unit normals, 4 x int8 octahedral (stride 4).
    std::vector<float> normals;
    for (int i = 0; i < 64; ++i) {
        const float a = float(i) * 0.37f, b = float(i) * 0.11f;
        // meshopt_encodeFilterOct reads four floats per vertex (xyz + w).
        normals.insert(normals.end(), {std::cos(a) * std::cos(b), std::sin(b), std::sin(a) * std::cos(b), 1.0f});
    }
    const size_t count = normals.size() / 4;
    std::vector<int8_t> oct(count * 4);
    meshopt_encodeFilterOct(oct.data(), count, 4, 8, normals.data());
    std::vector<uint8_t> enc(meshopt_encodeVertexBufferBound(count, 4));
    enc.resize(meshopt_encodeVertexBuffer(enc.data(), enc.size(), oct.data(), count, 4));

    // Positions with a shared exponent (stride 12).
    std::vector<float> pos;
    for (size_t i = 0; i < count; ++i) pos.insert(pos.end(), {float(i) * 0.25f, -3.5f, 1000.0f + float(i)});
    std::vector<uint32_t> expv(pos.size());
    meshopt_encodeFilterExp(expv.data(), count, 12, 15, pos.data(), meshopt_EncodeExpSharedVector);
    std::vector<uint8_t> enc2(meshopt_encodeVertexBufferBound(count, 12));
    enc2.resize(meshopt_encodeVertexBuffer(enc2.data(), enc2.size(), expv.data(), count, 12));

    std::vector<uint8_t> bin = enc;
    while (bin.size() % 4) bin.push_back(0);
    const size_t at2 = bin.size();
    bin.insert(bin.end(), enc2.begin(), enc2.end());
    const std::string json =
        R"({"asset":{"version":"2.0"},"extensionsUsed":["EXT_meshopt_compression"],
        "buffers":[{"byteLength":)" +
        std::to_string(bin.size()) + R"(}],
        "bufferViews":[{"buffer":0,"byteLength":)" +
        std::to_string(count * 4) + R"(,"byteStride":4,
          "extensions":{"EXT_meshopt_compression":{"buffer":0,"byteLength":)" +
        std::to_string(enc.size()) + R"(,"byteStride":4,"mode":"ATTRIBUTES","filter":"OCTAHEDRAL","count":)" +
        std::to_string(count) + R"(}}},
          {"buffer":0,"byteLength":)" +
        std::to_string(count * 12) + R"(,"byteStride":12,
          "extensions":{"EXT_meshopt_compression":{"buffer":0,"byteOffset":)" +
        std::to_string(at2) + R"(,"byteLength":)" + std::to_string(enc2.size()) +
        R"(,"byteStride":12,"mode":"ATTRIBUTES","filter":"EXPONENTIAL","count":)" + std::to_string(count) + R"(}}}]})";
    const GlbResult r = glb_decompress(make_glb(json, bin));
    REQUIRE(r.ok);
    Parsed p;
    parse(r.bytes, p);
    const auto n = p.view(0);
    for (size_t i = 0; i < count; ++i) {
        for (int k = 0; k < 3; ++k) {
            CHECK(float(int8_t(n[i * 4 + k])) / 127.0f == Catch::Approx(normals[i * 4 + k]).margin(0.03));
        }
    }
    const auto e = p.view(1);
    std::vector<float> got(count * 3);
    std::memcpy(got.data(), e.data(), e.size());
    for (size_t i = 0; i < got.size(); ++i) CHECK(got[i] == Catch::Approx(pos[i]).margin(0.05));
}

TEST_CASE("glb: uses_meshopt needs only the header and JSON chunk", "[glb]") {
    const Mesh m;
    const auto glb = packed_glb(m);
    REQUIRE(glb_uses_meshopt(glb));
    const size_t json_len = size_t(glb[12]) | size_t(glb[13]) << 8 | size_t(glb[14]) << 16 | size_t(glb[15]) << 24;
    CHECK(glb_uses_meshopt(std::span(glb).first(20 + json_len)));
    CHECK_FALSE(glb_uses_meshopt(std::span(glb).first(20 + json_len - 1)));
    CHECK_FALSE(glb_uses_meshopt(std::span(glb).first(19)));
}

TEST_CASE("glb: files without meshopt pass through", "[glb]") {
    const auto glb = make_glb(R"({"asset":{"version":"2.0"}})", {});
    CHECK_FALSE(glb_uses_meshopt(glb));
    const GlbResult r = glb_decompress(glb);
    REQUIRE(r.ok);
    CHECK(r.bytes == glb);
}

TEST_CASE("glb: bad input is refused, not crashed on", "[glb]") {
    CHECK_FALSE(glb_decompress(std::vector<uint8_t>{1, 2, 3}).ok);
    CHECK(glb_decompress(std::vector<uint8_t>(32, 0)).error == "not a binary glTF file");

    const Mesh m;
    auto glb = packed_glb(m);
    // Truncated: header length says more than we have.
    auto cut = glb;
    cut.resize(cut.size() - 16);
    CHECK_FALSE(glb_decompress(cut).ok);

    // Corrupt compressed bytes: the codec rejects them.
    auto bad = glb;
    for (size_t i = bad.size() - 64; i < bad.size(); ++i) bad[i] ^= 0xA5;
    const GlbResult r = glb_decompress(bad);
    CHECK_FALSE(r.ok);
    CHECK_FALSE(r.error.empty());

    // A plain view that points into the fallback buffer has no data.
    const std::string json = R"({"asset":{"version":"2.0"},"extensionsUsed":["EXT_meshopt_compression"],
      "buffers":[{"byteLength":4},{"byteLength":8,"extensions":{"EXT_meshopt_compression":{"fallback":true}}}],
      "bufferViews":[{"buffer":1,"byteLength":8}]})";
    CHECK(glb_decompress(make_glb(json, {0, 0, 0, 0})).error.find("outside") != std::string::npos);

    // Huge counts are refused before allocating.
    const std::string huge = R"({"asset":{"version":"2.0"},"extensionsUsed":["EXT_meshopt_compression"],
      "buffers":[{"byteLength":4}],
      "bufferViews":[{"buffer":0,"byteLength":4,"extensions":{"EXT_meshopt_compression":
        {"buffer":0,"byteLength":4,"byteStride":256,"mode":"ATTRIBUTES","count":100000000000}}}]})";
    CHECK(glb_decompress(make_glb(huge, {0, 0, 0, 0})).error.find("count") != std::string::npos);
}
