#include "webspace/core/glb.hpp"

#include <yyjson.h>

#include <cstring>
#include <memory>
#include <string_view>

#include "meshoptimizer.h"

namespace webspace::core {

namespace {

constexpr uint32_t kMagic = 0x46546C67;      // "glTF"
constexpr uint32_t kChunkJson = 0x4E4F534A;  // "JSON"
constexpr uint32_t kChunkBin = 0x004E4942;   // "BIN\0"
constexpr std::string_view kMeshoptExt[] = {"EXT_meshopt_compression", "KHR_meshopt_compression"};

uint32_t rd32(const uint8_t* p) {
    return uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24);
}

void wr32(std::vector<uint8_t>& out, uint32_t v) {
    for (int i = 0; i < 4; ++i) out.push_back(uint8_t(v >> (8 * i)));
}

size_t align4(size_t n) {
    return (n + 3) & ~size_t{3};
}

struct Glb {
    std::span<const uint8_t> json;
    std::span<const uint8_t> bin;  // may be empty
};

bool split(std::span<const uint8_t> glb, Glb& out, std::string& err) {
    if (glb.size() < 20 || rd32(glb.data()) != kMagic) {
        err = "not a binary glTF file";
        return false;
    }
    if (rd32(glb.data() + 4) != 2) {
        err = "only glTF 2.0 is supported";
        return false;
    }
    const size_t total = rd32(glb.data() + 8);
    if (total > glb.size()) {
        err = "file is truncated";
        return false;
    }
    size_t at = 12;
    bool have_json = false;
    while (at + 8 <= total) {
        const size_t len = rd32(glb.data() + at);
        const uint32_t type = rd32(glb.data() + at + 4);
        at += 8;
        if (len > total - at) {
            err = "chunk runs past the end of the file";
            return false;
        }
        const auto chunk = glb.subspan(at, len);
        if (!have_json) {
            if (type != kChunkJson) {
                err = "first chunk is not JSON";
                return false;
            }
            out.json = chunk;
            have_json = true;
        } else if (type == kChunkBin && out.bin.empty()) {
            out.bin = chunk;
        }
        at += align4(len);
    }
    if (!have_json) err = "no JSON chunk";
    return have_json;
}

struct DocFree {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
    void operator()(yyjson_mut_doc* d) const { yyjson_mut_doc_free(d); }
};

bool is_meshopt(const char* name) {
    for (auto e : kMeshoptExt)
        if (e == name) return true;
    return false;
}

yyjson_mut_val* meshopt_ext(yyjson_mut_val* obj, const char** which) {
    yyjson_mut_val* exts = yyjson_mut_obj_get(obj, "extensions");
    if (!yyjson_mut_is_obj(exts)) return nullptr;
    for (auto e : kMeshoptExt) {
        if (yyjson_mut_val* v = yyjson_mut_obj_getn(exts, e.data(), e.size())) {
            if (which) *which = e.data();
            return v;
        }
    }
    return nullptr;
}

void remove_ext(yyjson_mut_val* obj, const char* which) {
    yyjson_mut_val* exts = yyjson_mut_obj_get(obj, "extensions");
    yyjson_mut_obj_remove_key(exts, which);
    if (yyjson_mut_obj_size(exts) == 0) yyjson_mut_obj_remove_key(obj, "extensions");
}

// Drops names from an extensionsUsed / extensionsRequired array.
template <typename Pred>
void filter_names(yyjson_mut_doc* doc, yyjson_mut_val* root, const char* key, Pred drop) {
    yyjson_mut_val* arr = yyjson_mut_obj_get(root, key);
    if (!yyjson_mut_is_arr(arr)) return;
    yyjson_mut_val* kept = yyjson_mut_arr(doc);
    size_t i, n;
    yyjson_mut_val* v;
    yyjson_mut_arr_foreach(arr, i, n, v) {
        if (!yyjson_mut_is_str(v) || !drop(yyjson_mut_get_str(v)))
            yyjson_mut_arr_add_val(kept, yyjson_mut_val_mut_copy(doc, v));
    }
    if (yyjson_mut_arr_size(kept) == 0)
        yyjson_mut_obj_remove_key(root, key);
    else
        yyjson_mut_obj_put(root, yyjson_mut_strcpy(doc, key), kept);
}

uint64_t get_u64(yyjson_mut_val* obj, const char* key, uint64_t def = 0) {
    yyjson_mut_val* v = yyjson_mut_obj_get(obj, key);
    return yyjson_mut_is_uint(v) ? yyjson_mut_get_uint(v) : def;
}

std::string get_str(yyjson_mut_val* obj, const char* key) {
    yyjson_mut_val* v = yyjson_mut_obj_get(obj, key);
    return yyjson_mut_is_str(v) ? std::string(yyjson_mut_get_str(v), yyjson_mut_get_len(v)) : std::string();
}

// Decodes one compressed view into out (count * stride bytes).
bool decode_view(yyjson_mut_val* ext, std::span<const uint8_t> bin, std::vector<uint8_t>& out, std::string& err) {
    const uint64_t src_buffer = get_u64(ext, "buffer", UINT64_MAX);
    const uint64_t off = get_u64(ext, "byteOffset");
    const uint64_t len = get_u64(ext, "byteLength");
    const uint64_t stride = get_u64(ext, "byteStride");
    const uint64_t count = get_u64(ext, "count");
    const std::string mode = get_str(ext, "mode");
    std::string filter = get_str(ext, "filter");
    if (filter.empty()) filter = "NONE";
    if (src_buffer != 0) {
        err = "compressed data must be in the GLB's own buffer";
        return false;
    }
    if (off > bin.size() || len > bin.size() - off) {
        err = "compressed data runs past the buffer";
        return false;
    }
    if (stride == 0 || stride > 256 || count == 0 || count > kGlbMaxDecodedBytes / stride) {
        err = "bad count or byteStride";
        return false;
    }
    out.assign(size_t(count * stride), 0);
    const unsigned char* src = bin.data() + off;
    int rc = -1;
    if (mode == "ATTRIBUTES") {
        if (stride % 4 != 0) {
            err = "ATTRIBUTES needs a byteStride that is a multiple of 4";
            return false;
        }
        rc = meshopt_decodeVertexBuffer(out.data(), count, stride, src, len);
    } else if (mode == "TRIANGLES" || mode == "INDICES") {
        if (stride != 2 && stride != 4) {
            err = "indices must be 2 or 4 bytes";
            return false;
        }
        if (mode == "TRIANGLES" && count % 3 != 0) {
            err = "TRIANGLES count is not a multiple of 3";
            return false;
        }
        rc = mode == "TRIANGLES" ? meshopt_decodeIndexBuffer(out.data(), count, stride, src, len)
                                 : meshopt_decodeIndexSequence(out.data(), count, stride, src, len);
    } else {
        err = "unknown meshopt mode '" + mode + "'";
        return false;
    }
    if (rc != 0) {
        err = "meshopt data is corrupt";
        return false;
    }
    if (filter == "NONE") return true;
    if (mode != "ATTRIBUTES") {
        err = "filters apply to ATTRIBUTES only";
        return false;
    }
    if (filter == "OCTAHEDRAL" && (stride == 4 || stride == 8)) {
        meshopt_decodeFilterOct(out.data(), count, stride);
    } else if (filter == "QUATERNION" && stride == 8) {
        meshopt_decodeFilterQuat(out.data(), count, stride);
    } else if (filter == "EXPONENTIAL" && stride % 4 == 0) {
        meshopt_decodeFilterExp(out.data(), count, stride);
    } else if (filter == "COLOR" && (stride == 4 || stride == 8)) {
        meshopt_decodeFilterColor(out.data(), count, stride);
    } else {
        err = "unsupported filter '" + filter + "' for byteStride " + std::to_string(stride);
        return false;
    }
    return true;
}

bool lists_meshopt(yyjson_val* root) {
    yyjson_val* used = yyjson_obj_get(root, "extensionsUsed");
    size_t i, n;
    yyjson_val* v;
    yyjson_arr_foreach(used, i, n, v) {
        if (yyjson_is_str(v) && is_meshopt(yyjson_get_str(v))) return true;
    }
    return false;
}

}  // namespace

GlbChunks glb_chunks(std::span<const uint8_t> glb) {
    GlbChunks r;
    Glb parts;
    r.ok = split(glb, parts, r.error);
    if (r.ok) {
        r.json = parts.json;
        r.bin = parts.bin;
    }
    return r;
}

bool glb_uses_meshopt(std::span<const uint8_t> glb) {
    // Only the 12-byte header and the JSON chunk are read, so a prefix of the
    // file that holds them is enough (the total length is not checked here).
    if (glb.size() < 20 || rd32(glb.data()) != kMagic || rd32(glb.data() + 16) != kChunkJson) return false;
    const size_t len = rd32(glb.data() + 12);
    if (len > glb.size() - 20) return false;
    std::unique_ptr<yyjson_doc, DocFree> doc(yyjson_read(reinterpret_cast<const char*>(glb.data() + 20), len, 0));
    return doc && lists_meshopt(yyjson_doc_get_root(doc.get()));
}

GlbResult glb_decompress(std::span<const uint8_t> glb) {
    GlbResult r;
    Glb parts;
    if (!split(glb, parts, r.error)) return r;
    std::unique_ptr<yyjson_doc, DocFree> in(
        yyjson_read(reinterpret_cast<const char*>(parts.json.data()), parts.json.size(), 0));
    if (!in) {
        r.error = "JSON chunk is not valid JSON";
        return r;
    }
    if (!lists_meshopt(yyjson_doc_get_root(in.get()))) {
        r.ok = true;
        r.bytes.assign(glb.begin(), glb.end());
        return r;
    }
    std::unique_ptr<yyjson_mut_doc, DocFree> doc(yyjson_doc_mut_copy(in.get(), nullptr));
    yyjson_mut_val* root = yyjson_mut_doc_get_root(doc.get());

    // Buffer 0 is the BIN chunk; any other buffer must be a meshopt fallback
    // (no data). External .bin files are not part of a space.
    yyjson_mut_val* buffers = yyjson_mut_obj_get(root, "buffers");
    size_t i, n;
    yyjson_mut_val* b;
    yyjson_mut_arr_foreach(buffers, i, n, b) {
        if (i == 0 && !yyjson_mut_obj_get(b, "uri")) continue;
        yyjson_mut_val* ext = meshopt_ext(b, nullptr);
        if (!ext || !yyjson_mut_is_true(yyjson_mut_obj_get(ext, "fallback"))) {
            r.error = "buffer " + std::to_string(i) + " is not in the GLB";
            return r;
        }
    }

    std::vector<uint8_t> bin;
    std::vector<uint8_t> decoded;
    yyjson_mut_val* views = yyjson_mut_obj_get(root, "bufferViews");
    yyjson_mut_val* view;
    yyjson_mut_arr_foreach(views, i, n, view) {
        const char* which = nullptr;
        std::span<const uint8_t> data;
        if (yyjson_mut_val* ext = meshopt_ext(view, &which)) {
            if (!decode_view(ext, parts.bin, decoded, r.error)) {
                r.error = "bufferView " + std::to_string(i) + ": " + r.error;
                return r;
            }
            data = decoded;
            remove_ext(view, which);
        } else {
            const uint64_t buf = get_u64(view, "buffer", UINT64_MAX);
            const uint64_t off = get_u64(view, "byteOffset");
            const uint64_t len = get_u64(view, "byteLength");
            if (buf != 0 || off > parts.bin.size() || len > parts.bin.size() - off) {
                r.error = "bufferView " + std::to_string(i) + " points outside the GLB's buffer";
                return r;
            }
            data = parts.bin.subspan(size_t(off), size_t(len));
        }
        if (bin.size() + data.size() > kGlbMaxDecodedBytes) {
            r.error = "decoded data is over 1 GiB";
            return r;
        }
        bin.resize(align4(bin.size()), 0);
        const size_t at = bin.size();
        bin.insert(bin.end(), data.begin(), data.end());
        yyjson_mut_obj_put(view, yyjson_mut_str(doc.get(), "buffer"), yyjson_mut_uint(doc.get(), 0));
        yyjson_mut_obj_put(view, yyjson_mut_str(doc.get(), "byteOffset"), yyjson_mut_uint(doc.get(), at));
        yyjson_mut_obj_put(view, yyjson_mut_str(doc.get(), "byteLength"), yyjson_mut_uint(doc.get(), data.size()));
    }
    bin.resize(align4(bin.size()), 0);

    yyjson_mut_val* one = yyjson_mut_arr(doc.get());
    yyjson_mut_val* buf0 = yyjson_mut_arr_add_obj(doc.get(), one);
    yyjson_mut_obj_add_uint(doc.get(), buf0, "byteLength", bin.size());
    yyjson_mut_obj_put(root, yyjson_mut_str(doc.get(), "buffers"), one);

    filter_names(doc.get(), root, "extensionsUsed", [](const char* s) { return is_meshopt(s); });
    filter_names(doc.get(), root, "extensionsRequired",
                 [](const char* s) { return is_meshopt(s) || std::string_view(s) == "KHR_mesh_quantization"; });

    size_t json_len = 0;
    std::unique_ptr<char, decltype(&free)> json(yyjson_mut_write(doc.get(), 0, &json_len), &free);
    if (!json) {
        r.error = "cannot write JSON";
        return r;
    }
    const size_t json_padded = align4(json_len);
    std::vector<uint8_t>& out = r.bytes;
    out.reserve(12 + 8 + json_padded + 8 + bin.size());
    wr32(out, kMagic);
    wr32(out, 2);
    wr32(out, uint32_t(12 + 8 + json_padded + (bin.empty() ? 0 : 8 + bin.size())));
    wr32(out, uint32_t(json_padded));
    wr32(out, kChunkJson);
    out.insert(out.end(), json.get(), json.get() + json_len);
    out.resize(out.size() + (json_padded - json_len), ' ');
    if (!bin.empty()) {
        wr32(out, uint32_t(bin.size()));
        wr32(out, kChunkBin);
        out.insert(out.end(), bin.begin(), bin.end());
    }
    r.ok = true;
    return r;
}

}  // namespace webspace::core
