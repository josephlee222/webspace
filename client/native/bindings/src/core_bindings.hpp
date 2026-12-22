#pragma once
// GDScript access to core URL and manifest parsing. Results are Dictionaries
// so scripts can read them without extra wrapper classes:
//   var u := WebspaceUrl.parse_input("192.168.1.20:8080/plaza")
//   if u.ok: print(u.url, u.secure)

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <filesystem>
#include <string>
#include <string_view>

namespace webspace {

namespace core {
struct Manifest;
}

godot::String to_godot(std::string_view s);
std::string to_std(const godot::String& s);
// A file path from Godot (UTF-8): u8path semantics, so non-ASCII user
// folders work on Windows, where a narrow string means the ANSI code page.
std::filesystem::path to_path(const godot::String& s);
// The manifest as the Dictionary WebspaceManifest.parse() returns under "manifest".
godot::Dictionary manifest_to_dict(const core::Manifest& m);

class WebspaceUrl : public godot::Object {
    GDCLASS(WebspaceUrl, godot::Object)

protected:
    static void _bind_methods();

public:
    // { ok, error, url, origin, scheme, host, port, path, fragment,
    //   without_fragment, secure, local }
    static godot::Dictionary parse_input(const godot::String& text);
    static godot::Dictionary parse(const godot::String& text);
    static godot::Dictionary resolve(const godot::String& base, const godot::String& reference);
};

class WebspaceManifest : public godot::Object {
    GDCLASS(WebspaceManifest, godot::Object)

protected:
    static void _bind_methods();

public:
    // { ok, error (code name), message, manifest: { title, description,
    //   thumbnail, scene: {url, sha256, bytes}, scene_desktop, chunks: [...],
    //   spawn, gravity, sky, realtime_session, auth_mode,
    //   asset_origins, allowed_origins } }
    static godot::Dictionary parse(const godot::PackedByteArray& bytes, const godot::String& manifest_url);
    static godot::String media_type();
};

// Binary glTF helpers. Spaces packed by tools/pack use EXT_meshopt_compression,
// which Godot's importer does not read; decompress() turns such a file into a
// plain GLB for GLTFDocument.append_from_buffer(). Call it on a worker thread:
//   var bytes := FileAccess.get_file_as_bytes(path)
//   if WebspaceGlb.uses_meshopt(bytes):
//       var d := WebspaceGlb.decompress(bytes)   # { ok, error, bytes }
class WebspaceGlb : public godot::Object {
    GDCLASS(WebspaceGlb, godot::Object)

protected:
    static void _bind_methods();

public:
    static bool uses_meshopt(const godot::PackedByteArray& bytes);
    static godot::Dictionary decompress(const godot::PackedByteArray& bytes);
    // A mesh's colours (linear in glTF files) as sRGB, for VertexColours.
    static godot::PackedColorArray srgb_colors(const godot::PackedColorArray& linear);
};

// Avatar files, on the importer's worker thread:
//   var info := WebspaceAvatar.inspect(bytes)
//   # { ok, error, format ("vrm1" | "vrm0" | "gltf"), title, author, skinned,
//   #   fits, measures: [{key, value, limit}], humanoid: {vrm bone name: node},
//   #   node_names: PackedStringArray, springs: [{joints: PackedInt32Array,
//   #   stiffness, gravity, gravity_dir: Vector3, drag, radius}] }
class WebspaceAvatar : public godot::Object {
    GDCLASS(WebspaceAvatar, godot::Object)

protected:
    static void _bind_methods();

public:
    static godot::Dictionary inspect(const godot::PackedByteArray& bytes);
};

// Pane documents (core/pane.hpp), parsed off the main thread:
//   WebspacePane.parse(bytes) -> {ok, error, message, problems: PackedStringArray,
//     document: {width, height, pixels_per_metre, texture: Vector2i, title,
//     blocks: [{kind: "heading", text, name, value, selected, correct,
//     items: PackedStringArray, children: [...], number}]}}
class WebspacePane : public godot::Object {
    GDCLASS(WebspacePane, godot::Object)

protected:
    static void _bind_methods();

public:
    static godot::Dictionary parse(const godot::PackedByteArray& bytes);
};

}  // namespace webspace
