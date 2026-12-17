#pragma once
// Avatar files (v0.2 M9.3): what an imported VRM or humanoid glTF holds and
// whether it fits the phone budget, read from the GLB's JSON and image
// headers only (no geometry is decoded), on the importer's worker thread.
//
// VRM 1.0 (VRMC_vrm, VRMC_springBone) and VRM 0.x (VRM) bone maps come back
// with VRM 1.0 bone names; VRM 0.x thumbs are renamed to 1.0's
// (thumbProximal -> thumbMetacarpal and so on). A plain glTF has no map:
// the app matches its bone names (AvatarBones).

#include <array>
#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <utility>
#include <vector>

namespace webspace::core {

// The phone budget (build plan M9.3).
struct AvatarBudget {
    uint64_t bytes = 8u << 20;
    uint64_t triangles = 32000;
    uint32_t textures = 4;
    uint32_t texture_side = 2048;
    uint32_t materials = 8;
    uint32_t bones = 128;
    uint32_t spring_chains = 32;
};

// One line of the budget: what was measured against its limit.
struct AvatarMeasure {
    std::string key;  // "bytes", "triangles", "textures", "texture_side", "materials", "bones", "spring_chains"
    uint64_t value = 0;
    uint64_t limit = 0;
    bool over() const { return value > limit; }
};

// A chain of spring bones (hair, skirts). VRM 1.0 lists every joint; VRM
// 0.x lists only the chain's first bone (the app follows its children).
struct AvatarSpring {
    std::vector<int> joints;  // node indices
    float stiffness = 1.0f;
    float gravity = 0.0f;
    std::array<float, 3> gravity_dir{0.0f, -1.0f, 0.0f};
    float drag = 0.4f;
    float radius = 0.02f;
};

struct AvatarInfo {
    bool ok = false;
    std::string error;                                  // why the file could not be read (when !ok)
    std::string format;                                 // "vrm1", "vrm0" or "gltf"
    std::string title;                                  // VRM meta name / title, else the first scene's name
    std::string author;                                 // VRM meta authors / author
    bool skinned = false;                               // has a skin with joints
    std::vector<AvatarMeasure> measures;                // every budget line, in a fixed order
    std::vector<std::pair<std::string, int>> humanoid;  // VRM 1.0 bone name -> node index
    std::vector<std::string> node_names;                // node index -> name
    std::vector<AvatarSpring> springs;

    bool fits() const;  // ok and no measure over its limit
};

// Reads a GLB (a .vrm file is a GLB). Never throws; bad input gives !ok.
AvatarInfo inspect_avatar(std::span<const uint8_t> glb, const AvatarBudget& budget = {});

}  // namespace webspace::core
