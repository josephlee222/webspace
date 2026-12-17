#include "webspace/core/avatar.hpp"

#include <yyjson.h>

#include <algorithm>
#include <memory>
#include <set>
#include <string_view>

#include "webspace/core/glb.hpp"

namespace webspace::core {

namespace {

struct DocFree {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
};

// Most nodes, accessors and so on we look at (a hostile file can list
// millions; the budget is far below this anyway).
constexpr size_t kMaxItems = 200000;

std::string str_of(yyjson_val* obj, const char* key) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    return yyjson_is_str(v) ? std::string(yyjson_get_str(v), yyjson_get_len(v)) : std::string();
}

int int_of(yyjson_val* obj, const char* key, int fallback = -1) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    if (yyjson_is_uint(v) && yyjson_get_uint(v) <= uint64_t(INT32_MAX)) return int(yyjson_get_uint(v));
    if (yyjson_is_sint(v) && yyjson_get_sint(v) >= 0 && yyjson_get_sint(v) <= INT32_MAX) return int(yyjson_get_sint(v));
    return fallback;
}

float num_of(yyjson_val* obj, const char* key, float fallback) {
    yyjson_val* v = yyjson_obj_get(obj, key);
    if (!yyjson_is_num(v)) return fallback;
    const double d = yyjson_get_num(v);
    return (d == d && d > -1e6 && d < 1e6) ? float(d) : fallback;
}

uint32_t rd32le(const uint8_t* p) {
    return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}

uint32_t rd32be(const uint8_t* p) {
    return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | uint32_t(p[3]);
}

// Width and height from a PNG, JPEG or KTX2 header; {0, 0} when unknown.
std::pair<uint32_t, uint32_t> image_size(std::span<const uint8_t> b) {
    if (b.size() >= 24 && b[1] == 'P' && b[2] == 'N' && b[3] == 'G') return {rd32be(&b[16]), rd32be(&b[20])};
    if (b.size() >= 28 && b[0] == 0xAB && b[1] == 'K' && b[2] == 'T' && b[3] == 'X' && b[5] == '2')
        return {rd32le(&b[20]), rd32le(&b[24])};
    if (b.size() >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
        size_t i = 2;
        while (i + 9 < b.size()) {
            if (b[i] != 0xFF) return {0, 0};
            const uint8_t m = b[i + 1];
            if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) {
                i += 2;
                continue;
            }
            const size_t len = (size_t(b[i + 2]) << 8) | b[i + 3];
            if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
                return {(uint32_t(b[i + 7]) << 8) | b[i + 8], (uint32_t(b[i + 5]) << 8) | b[i + 6]};
            }
            if (len < 2) return {0, 0};
            i += 2 + len;
        }
    }
    return {0, 0};
}

uint64_t triangles_of(yyjson_val* root) {
    yyjson_val* accessors = yyjson_obj_get(root, "accessors");
    const size_t n_acc = yyjson_arr_size(accessors);
    auto count_of = [&](int i) -> uint64_t {
        if (i < 0 || size_t(i) >= n_acc) return 0;
        yyjson_val* c = yyjson_obj_get(yyjson_arr_get(accessors, size_t(i)), "count");
        return yyjson_is_uint(c) ? yyjson_get_uint(c) : 0;
    };
    uint64_t tris = 0;
    size_t i, max;
    yyjson_val* mesh;
    yyjson_arr_foreach(yyjson_obj_get(root, "meshes"), i, max, mesh) {
        size_t j, jmax;
        yyjson_val* prim;
        yyjson_arr_foreach(yyjson_obj_get(mesh, "primitives"), j, jmax, prim) {
            const int mode = int_of(prim, "mode", 4);
            uint64_t n = count_of(int_of(prim, "indices"));
            if (n == 0) n = count_of(int_of(yyjson_obj_get(prim, "attributes"), "POSITION"));
            if (mode == 4) tris += n / 3;
            if ((mode == 5 || mode == 6) && n >= 3) tris += n - 2;
        }
    }
    return tris;
}

// VRM 0.x bone names that differ in 1.0.
std::string vrm0_to_1(std::string name) {
    static const std::pair<std::string_view, std::string_view> kThumbs[] = {
        {"ThumbProximal", "ThumbMetacarpal"},
        {"ThumbIntermediate", "ThumbProximal"},
    };
    for (const auto& [from, to] : kThumbs) {
        const size_t at = name.find(from);
        if (at != std::string::npos) return name.substr(0, at) + std::string(to) + name.substr(at + from.size());
    }
    return name;
}

void read_vrm1(yyjson_val* ext, AvatarInfo& info) {
    yyjson_val* vrm = yyjson_obj_get(ext, "VRMC_vrm");
    yyjson_val* meta = yyjson_obj_get(vrm, "meta");
    info.title = str_of(meta, "name");
    yyjson_val* authors = yyjson_obj_get(meta, "authors");
    if (yyjson_is_str(yyjson_arr_get_first(authors))) {
        yyjson_val* a = yyjson_arr_get_first(authors);
        info.author.assign(yyjson_get_str(a), yyjson_get_len(a));
    }
    size_t i, max;
    yyjson_val *key, *bone;
    yyjson_obj_foreach(yyjson_obj_get(yyjson_obj_get(vrm, "humanoid"), "humanBones"), i, max, key, bone) {
        const int node = int_of(bone, "node");
        if (node >= 0) info.humanoid.emplace_back(std::string(yyjson_get_str(key), yyjson_get_len(key)), node);
    }
    yyjson_val* spring;
    yyjson_arr_foreach(yyjson_obj_get(yyjson_obj_get(ext, "VRMC_springBone"), "springs"), i, max, spring) {
        AvatarSpring s;
        size_t j, jmax;
        yyjson_val* joint;
        yyjson_arr_foreach(yyjson_obj_get(spring, "joints"), j, jmax, joint) {
            const int node = int_of(joint, "node");
            if (node < 0) continue;
            if (s.joints.empty()) {
                s.stiffness = num_of(joint, "stiffness", 1.0f);
                s.gravity = num_of(joint, "gravityPower", 0.0f);
                s.drag = num_of(joint, "dragForce", 0.5f);
                s.radius = num_of(joint, "hitRadius", 0.0f);
                yyjson_val* dir = yyjson_obj_get(joint, "gravityDir");
                for (size_t k = 0; k < 3 && yyjson_arr_size(dir) == 3; ++k) {
                    yyjson_val* d = yyjson_arr_get(dir, k);
                    if (yyjson_is_num(d)) s.gravity_dir[k] = float(yyjson_get_num(d));
                }
            }
            s.joints.push_back(node);
        }
        if (!s.joints.empty()) info.springs.push_back(std::move(s));
    }
}

void read_vrm0(yyjson_val* ext, AvatarInfo& info) {
    yyjson_val* vrm = yyjson_obj_get(ext, "VRM");
    yyjson_val* meta = yyjson_obj_get(vrm, "meta");
    info.title = str_of(meta, "title");
    info.author = str_of(meta, "author");
    size_t i, max;
    yyjson_val* bone;
    yyjson_arr_foreach(yyjson_obj_get(yyjson_obj_get(vrm, "humanoid"), "humanBones"), i, max, bone) {
        const std::string name = str_of(bone, "bone");
        const int node = int_of(bone, "node");
        if (!name.empty() && node >= 0) info.humanoid.emplace_back(vrm0_to_1(name), node);
    }
    yyjson_val* group;
    yyjson_arr_foreach(yyjson_obj_get(yyjson_obj_get(vrm, "secondaryAnimation"), "boneGroups"), i, max, group) {
        AvatarSpring base;
        base.stiffness = num_of(group, "stiffiness", num_of(group, "stiffness", 1.0f));  // the 0.x spelling
        base.gravity = num_of(group, "gravityPower", 0.0f);
        base.drag = num_of(group, "dragForce", 0.4f);
        base.radius = num_of(group, "hitRadius", 0.02f);
        yyjson_val* dir = yyjson_obj_get(group, "gravityDir");
        base.gravity_dir = {num_of(dir, "x", 0.0f), num_of(dir, "y", -1.0f), num_of(dir, "z", 0.0f)};
        size_t j, jmax;
        yyjson_val* root;
        yyjson_arr_foreach(yyjson_obj_get(group, "bones"), j, jmax, root) {
            if (!yyjson_is_uint(root) || yyjson_get_uint(root) > uint64_t(INT32_MAX)) continue;
            AvatarSpring s = base;
            s.joints.push_back(int(yyjson_get_uint(root)));
            info.springs.push_back(std::move(s));
        }
    }
}

}  // namespace

bool AvatarInfo::fits() const {
    return ok && std::none_of(measures.begin(), measures.end(), [](const AvatarMeasure& m) { return m.over(); });
}

AvatarInfo inspect_avatar(std::span<const uint8_t> glb, const AvatarBudget& budget) {
    AvatarInfo info;
    const GlbChunks chunks = glb_chunks(glb);
    if (!chunks.ok) {
        info.error = chunks.error;
        return info;
    }
    yyjson_read_err rerr;
    std::unique_ptr<yyjson_doc, DocFree> doc(yyjson_read_opts(
        reinterpret_cast<char*>(const_cast<uint8_t*>(chunks.json.data())), chunks.json.size(), 0, nullptr, &rerr));
    yyjson_val* root = doc ? yyjson_doc_get_root(doc.get()) : nullptr;
    if (!yyjson_is_obj(root)) {
        info.error = "the glTF JSON is not readable";
        return info;
    }
    yyjson_val* nodes = yyjson_obj_get(root, "nodes");
    if (yyjson_arr_size(nodes) > kMaxItems || yyjson_arr_size(yyjson_obj_get(root, "accessors")) > kMaxItems) {
        info.error = "the file lists too many nodes or accessors";
        return info;
    }
    size_t i, max;
    yyjson_val* node;
    yyjson_arr_foreach(nodes, i, max, node) info.node_names.push_back(str_of(node, "name"));

    yyjson_val* ext = yyjson_obj_get(root, "extensions");
    if (yyjson_obj_get(ext, "VRMC_vrm")) {
        info.format = "vrm1";
        read_vrm1(ext, info);
    } else if (yyjson_obj_get(ext, "VRM")) {
        info.format = "vrm0";
        read_vrm0(ext, info);
    } else {
        info.format = "gltf";
    }
    // Keep only map entries and spring joints that name real nodes.
    const int n_nodes = int(info.node_names.size());
    std::erase_if(info.humanoid, [&](const auto& b) { return b.second >= n_nodes; });
    for (auto& s : info.springs) std::erase_if(s.joints, [&](int j) { return j >= n_nodes; });
    std::erase_if(info.springs, [](const AvatarSpring& s) { return s.joints.empty(); });
    if (info.title.empty()) {
        yyjson_val* scene = yyjson_arr_get_first(yyjson_obj_get(root, "scenes"));
        info.title = str_of(scene, "name");
    }

    std::set<int> joints;
    yyjson_val* skin;
    yyjson_arr_foreach(yyjson_obj_get(root, "skins"), i, max, skin) {
        size_t j, jmax;
        yyjson_val* joint;
        yyjson_arr_foreach(yyjson_obj_get(skin, "joints"), j, jmax, joint) {
            if (yyjson_is_uint(joint)) joints.insert(int(std::min<uint64_t>(yyjson_get_uint(joint), INT32_MAX)));
        }
    }
    info.skinned = !joints.empty();

    // Textures: count the images, and read each embedded one's size.
    yyjson_val* images = yyjson_obj_get(root, "images");
    yyjson_val* views = yyjson_obj_get(root, "bufferViews");
    uint32_t side = 0;
    yyjson_val* image;
    yyjson_arr_foreach(images, i, max, image) {
        const int view = int_of(image, "bufferView");
        if (view < 0 || size_t(view) >= yyjson_arr_size(views) || chunks.bin.empty()) continue;
        yyjson_val* v = yyjson_arr_get(views, size_t(view));
        const int offset = int_of(v, "byteOffset", 0);
        const int length = int_of(v, "byteLength", 0);
        if (offset < 0 || length <= 0 || size_t(offset) + size_t(length) > chunks.bin.size()) continue;
        const auto [w, h] = image_size(chunks.bin.subspan(size_t(offset), std::min<size_t>(size_t(length), 64 << 10)));
        side = std::max({side, w, h});
    }

    info.measures = {
        {"bytes", glb.size(), budget.bytes},
        {"triangles", triangles_of(root), budget.triangles},
        {"textures", yyjson_arr_size(images), budget.textures},
        {"texture_side", side, budget.texture_side},
        {"materials", yyjson_arr_size(yyjson_obj_get(root, "materials")), budget.materials},
        {"bones", joints.size(), budget.bones},
        {"spring_chains", info.springs.size(), budget.spring_chains},
    };
    info.ok = true;
    return info;
}

}  // namespace webspace::core
