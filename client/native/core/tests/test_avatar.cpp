// inspect_avatar: VRM 1.0 / 0.x / plain glTF avatars and the phone budget
// (v0.2 M9.3).

#include <catch2/catch_test_macros.hpp>
#include <string>
#include <vector>

#include "webspace/core/avatar.hpp"

using namespace webspace::core;

namespace {

void put32(std::vector<uint8_t>& v, uint32_t x) {
    for (int i = 0; i < 4; ++i) v.push_back(uint8_t(x >> (8 * i)));
}

std::vector<uint8_t> make_glb(std::string json, std::vector<uint8_t> bin = {}) {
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

std::vector<uint8_t> png_header(uint32_t w, uint32_t h) {
    std::vector<uint8_t> b = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n', 0, 0, 0, 13, 'I', 'H', 'D', 'R'};
    for (uint32_t v : {w, h})
        for (int i = 3; i >= 0; --i) b.push_back(uint8_t(v >> (8 * i)));
    b.insert(b.end(), {8, 6, 0, 0, 0});
    return b;
}

const AvatarMeasure& measure(const AvatarInfo& info, const std::string& key) {
    for (const auto& m : info.measures)
        if (m.key == key) return m;
    FAIL("no measure " << key);
    return info.measures.front();
}

const std::string kNodes = R"("nodes":[{"name":"Body","mesh":0,"skin":0},{"name":"J_Bip_C_Hips","children":[2]},)"
                           R"({"name":"J_Bip_C_Spine"},{"name":"Hair1","children":[4]},{"name":"Hair2"}],)"
                           R"("skins":[{"joints":[1,2,3,4]}],)"
                           R"("accessors":[{"count":300},{"count":600}],)"
                           R"("meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],)"
                           R"("materials":[{},{}],)";

}  // namespace

TEST_CASE("a VRM 1.0 avatar gives its bone map, springs and budget", "[avatar]") {
    const std::string json = R"({"asset":{"version":"2.0"},)" + kNodes +
                             R"("extensions":{"VRMC_vrm":{"meta":{"name":"Robo","authors":["Ann"]},)"
                             R"("humanoid":{"humanBones":{"hips":{"node":1},"spine":{"node":2},"head":{"node":99}}}},)"
                             R"("VRMC_springBone":{"springs":[{"joints":[{"node":3,"stiffness":0.5,"gravityPower":0.2,)"
                             R"("gravityDir":[0,-1,0],"dragForce":0.3,"hitRadius":0.05},{"node":4}]}]}}})";
    const auto info = inspect_avatar(make_glb(json));
    REQUIRE(info.ok);
    CHECK(info.format == "vrm1");
    CHECK(info.title == "Robo");
    CHECK(info.author == "Ann");
    CHECK(info.skinned);
    REQUIRE(info.humanoid.size() == 2);  // node 99 does not exist
    CHECK(info.humanoid[0] == std::pair<std::string, int>{"hips", 1});
    REQUIRE(info.springs.size() == 1);
    CHECK(info.springs[0].joints == std::vector<int>{3, 4});
    CHECK(info.springs[0].stiffness == 0.5f);
    CHECK(info.springs[0].radius == 0.05f);
    CHECK(measure(info, "triangles").value == 200);
    CHECK(measure(info, "bones").value == 4);
    CHECK(measure(info, "materials").value == 2);
    CHECK(measure(info, "spring_chains").value == 1);
    CHECK(info.node_names[1] == "J_Bip_C_Hips");
    CHECK(info.fits());
}

TEST_CASE("a VRM 0.x avatar's bones are renamed to 1.0's", "[avatar]") {
    const std::string json =
        R"({"asset":{"version":"2.0"},)" + kNodes +
        R"("extensions":{"VRM":{"meta":{"title":"Old","author":"Bo"},)"
        R"("humanoid":{"humanBones":[{"bone":"hips","node":1},{"bone":"leftThumbProximal","node":2},)"
        R"({"bone":"leftThumbIntermediate","node":3}]},)"
        R"("secondaryAnimation":{"boneGroups":[{"stiffiness":0.7,"gravityDir":{"x":0,"y":-1,"z":0},)"
        R"("bones":[3]}]}}}})";
    const auto info = inspect_avatar(make_glb(json));
    REQUIRE(info.ok);
    CHECK(info.format == "vrm0");
    CHECK(info.title == "Old");
    CHECK(info.author == "Bo");
    REQUIRE(info.humanoid.size() == 3);
    CHECK(info.humanoid[1].first == "leftThumbMetacarpal");
    CHECK(info.humanoid[2].first == "leftThumbProximal");
    REQUIRE(info.springs.size() == 1);
    CHECK(info.springs[0].joints == std::vector<int>{3});
    CHECK(info.springs[0].stiffness == 0.7f);
}

TEST_CASE("textures are measured from their headers and the budget is checked", "[avatar]") {
    std::vector<uint8_t> bin = png_header(4096, 1024);
    const std::string json =
        R"({"asset":{"version":"2.0"},"scenes":[{"name":"Plain"}],"nodes":[{"name":"a"}],)"
        R"("bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":29}],)"
        R"("images":[{"bufferView":0},{"bufferView":7},{"uri":"x.png"},{},{}],)"
        R"("accessors":[{"count":120000}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}]})";
    const auto info = inspect_avatar(make_glb(json, bin));
    REQUIRE(info.ok);
    CHECK(info.format == "gltf");
    CHECK(info.title == "Plain");
    CHECK_FALSE(info.skinned);
    CHECK(measure(info, "texture_side").value == 4096);
    CHECK(measure(info, "texture_side").over());
    CHECK(measure(info, "textures").value == 5);
    CHECK(measure(info, "triangles").value == 40000);
    CHECK_FALSE(info.fits());
    AvatarBudget roomy;
    roomy.triangles = 50000;
    roomy.textures = 8;
    roomy.texture_side = 4096;
    CHECK(inspect_avatar(make_glb(json, bin), roomy).fits());
}

TEST_CASE("broken files are refused without crashing", "[avatar]") {
    CHECK_FALSE(inspect_avatar({}).ok);
    const std::vector<uint8_t> junk(64, 0x41);
    CHECK_FALSE(inspect_avatar(junk).ok);
    CHECK_FALSE(inspect_avatar(make_glb("{not json")).ok);
    CHECK_FALSE(inspect_avatar(make_glb("[1,2]")).ok);
    // Wrong types everywhere still read.
    const auto odd = inspect_avatar(make_glb(
        R"({"nodes":5,"skins":[{"joints":"x"}],"extensions":{"VRMC_vrm":{"humanoid":{"humanBones":{"hips":{"node":-3}}}},)"
        R"("VRMC_springBone":{"springs":[{"joints":[{"node":"a"}]}]}}})"));
    REQUIRE(odd.ok);
    CHECK(odd.humanoid.empty());
    CHECK(odd.springs.empty());
}
