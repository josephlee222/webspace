#include "core_bindings.hpp"

#include <cstring>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include "webspace/core/avatar.hpp"
#include "webspace/core/glb.hpp"
#include "webspace/core/manifest.hpp"
#include "webspace/core/pane.hpp"
#include "webspace/core/url.hpp"

using godot::Array;
using godot::D_METHOD;
using godot::Dictionary;
using godot::String;

namespace webspace {

String to_godot(std::string_view s) {
    return String::utf8(s.data(), static_cast<int>(s.size()));
}

std::string to_std(const String& s) {
    const godot::CharString c = s.utf8();
    return {c.get_data(), static_cast<size_t>(c.length())};
}

std::filesystem::path to_path(const String& s) {
    const std::string u = to_std(s);
    return std::filesystem::path(std::u8string(u.begin(), u.end()));
}

namespace {

Dictionary url_dict(const std::optional<core::Url>& u, core::UrlError err) {
    Dictionary d;
    d["ok"] = u.has_value();
    d["error"] = to_godot(core::to_string(err));
    if (!u) return d;
    d["url"] = to_godot(u->str());
    d["origin"] = to_godot(u->origin());
    d["scheme"] = to_godot(u->scheme());
    d["host"] = to_godot(u->host());
    d["port"] = u->port();
    d["path"] = to_godot(u->path());
    d["fragment"] = to_godot(u->fragment());
    d["without_fragment"] = to_godot(u->without_fragment());
    d["secure"] = u->is_secure();
    d["local"] = core::Url::is_local_host(u->host());
    return d;
}

Dictionary asset_dict(const core::ManifestAsset& a) {
    Dictionary d;
    d["url"] = to_godot(a.url.str());
    d["sha256"] = to_godot(a.sha256);
    d["bytes"] = static_cast<int64_t>(a.bytes);
    return d;
}

const char* error_code(core::ManifestError e) {
    switch (e) {
        case core::ManifestError::None:
            return "";
        case core::ManifestError::TooLarge:
            return "too_large";
        case core::ManifestError::InvalidJson:
            return "invalid_json";
        case core::ManifestError::NotAManifest:
            return "not_a_manifest";
        case core::ManifestError::UpdateNeeded:
            return "update_needed";
        case core::ManifestError::MissingField:
            return "missing_field";
        case core::ManifestError::InvalidField:
            return "invalid_field";
        case core::ManifestError::OriginNotAllowed:
            return "origin_not_allowed";
    }
    return "unknown";
}

// environment.skybox, only the parts the space set (look["skybox"]).
Dictionary skybox_to_dict(const core::Skybox& s) {
    Dictionary d;
    if (!s.preset.empty()) d["preset"] = to_godot(s.preset);
    if (!s.horizon.empty()) d["horizon"] = to_godot(s.horizon);
    if (!s.skyline.empty()) d["skyline"] = to_godot(s.skyline);
    Dictionary clouds;
    if (s.clouds.cover) clouds["cover"] = *s.clouds.cover;
    if (s.clouds.speed) clouds["speed"] = *s.clouds.speed;
    if (!s.clouds.color.empty()) clouds["color"] = to_godot(s.clouds.color);
    if (!clouds.is_empty()) d["clouds"] = clouds;
    Dictionary time;
    if (s.hour) time["hour"] = *s.hour;
    if (s.cycle_minutes) time["cycle_minutes"] = *s.cycle_minutes;
    if (!time.is_empty()) d["time"] = time;
    return d;
}

// Only the parts the space set, so GDScript can tell "unset" from a value.
Dictionary look_to_dict(const core::Look& l) {
    auto put_colour = [](Dictionary& d, const char* key, const std::string& v) {
        if (!v.empty()) d[key] = to_godot(v);
    };
    auto put_number = [](Dictionary& d, const char* key, const std::optional<double>& v) {
        if (v) d[key] = *v;
    };
    Dictionary look;
    Dictionary sky;
    put_colour(sky, "top", l.sky_colors.top);
    put_colour(sky, "horizon", l.sky_colors.horizon);
    put_colour(sky, "ground", l.sky_colors.ground);
    if (!sky.is_empty()) look["sky_colors"] = sky;
    Dictionary sun;
    put_number(sun, "yaw", l.sun.yaw);
    put_number(sun, "elevation", l.sun.elevation);
    put_colour(sun, "color", l.sun.color);
    put_number(sun, "energy", l.sun.energy);
    if (l.sun.shadows) sun["shadows"] = *l.sun.shadows;
    if (!sun.is_empty()) look["sun"] = sun;
    Dictionary ambient;
    put_colour(ambient, "color", l.ambient.color);
    put_number(ambient, "energy", l.ambient.energy);
    if (!ambient.is_empty()) look["ambient"] = ambient;
    Dictionary fog;
    put_colour(fog, "color", l.fog.color);
    put_number(fog, "density", l.fog.density);
    if (!fog.is_empty()) look["fog"] = fog;
    Dictionary weather;
    put_number(weather, "rain", l.weather.rain);
    put_number(weather, "wet", l.weather.wet);
    put_number(weather, "wind", l.weather.wind);
    put_number(weather, "wind_yaw", l.weather.wind_yaw);
    if (!weather.is_empty()) look["weather"] = weather;
    if (!l.edges.empty()) look["edges"] = to_godot(l.edges);
    return look;
}

}  // namespace

Dictionary manifest_to_dict(const core::Manifest& m) {
    Dictionary d;
    d["url"] = to_godot(m.url.str());
    d["title"] = to_godot(m.title);
    d["description"] = to_godot(m.description);
    Array credits;
    for (const auto& c : m.credits) {
        Dictionary cd;
        cd["title"] = to_godot(c.title);
        cd["by"] = to_godot(c.by);
        cd["address"] = to_godot(c.address);
        credits.push_back(cd);
    }
    d["credits"] = credits;
    d["thumbnail"] = m.thumbnail ? to_godot(m.thumbnail->str()) : String();
    d["scene"] = asset_dict(m.scene);
    d["scene_desktop"] = m.scene_desktop ? asset_dict(*m.scene_desktop) : Dictionary();
    Array chunks;
    for (const auto& c : m.chunks) {
        Dictionary cd = asset_dict(c.asset);
        cd["id"] = to_godot(c.id);
        cd["min"] =
            godot::Vector3(static_cast<float>(c.min[0]), static_cast<float>(c.min[1]), static_cast<float>(c.min[2]));
        cd["max"] =
            godot::Vector3(static_cast<float>(c.max[0]), static_cast<float>(c.max[1]), static_cast<float>(c.max[2]));
        cd["load"] = c.load;
        cd["free"] = c.free;
        godot::PackedStringArray covers;
        for (const auto& id : c.covers) covers.push_back(to_godot(id));
        cd["covers"] = covers;
        chunks.push_back(cd);
    }
    d["chunks"] = chunks;
    d["spawn"] = to_godot(m.spawn);
    d["gravity"] = m.gravity;
    d["sky"] = m.sky ? to_godot(m.sky->str()) : String();
    d["accent"] = to_godot(m.accent);
    Dictionary look = look_to_dict(m.look);
    if (m.skybox) look["skybox"] = skybox_to_dict(*m.skybox);
    d["look"] = look;
    godot::PackedStringArray faces;
    for (const auto& f : m.sky_faces) faces.push_back(to_godot(f.str()));
    d["sky_faces"] = faces;
    d["realtime_session"] = m.realtime_session ? to_godot(m.realtime_session->str()) : godot::String();
    d["auth_mode"] = to_godot(m.auth_mode);
    d["logic"] = m.logic ? to_godot(m.logic->str()) : String();
    godot::PackedStringArray origins;
    for (const auto& o : m.asset_origins) origins.push_back(to_godot(o));
    d["asset_origins"] = origins;
    // What the Downloader should accept: the manifest's own origin plus the list.
    godot::PackedStringArray allowed = origins;
    allowed.push_back(to_godot(m.url.origin()));
    d["allowed_origins"] = allowed;
    return d;
}

void WebspaceUrl::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspaceUrl", D_METHOD("parse_input", "text"), &WebspaceUrl::parse_input);
    godot::ClassDB::bind_static_method("WebspaceUrl", D_METHOD("parse", "text"), &WebspaceUrl::parse);
    godot::ClassDB::bind_static_method("WebspaceUrl", D_METHOD("resolve", "base", "reference"), &WebspaceUrl::resolve);
}

Dictionary WebspaceUrl::parse_input(const String& text) {
    core::UrlError e = core::UrlError::None;
    auto u = core::Url::from_input(to_std(text), &e);
    return url_dict(u, e);
}

Dictionary WebspaceUrl::parse(const String& text) {
    core::UrlError e = core::UrlError::None;
    auto u = core::Url::parse(to_std(text), &e);
    return url_dict(u, e);
}

Dictionary WebspaceUrl::resolve(const String& base, const String& reference) {
    core::UrlError e = core::UrlError::None;
    auto b = core::Url::parse(to_std(base), &e);
    if (!b) return url_dict(b, e);
    auto u = b->resolve(to_std(reference), &e);
    return url_dict(u, e);
}

void WebspaceManifest::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspaceManifest", D_METHOD("parse", "bytes", "manifest_url"),
                                       &WebspaceManifest::parse);
    godot::ClassDB::bind_static_method("WebspaceManifest", D_METHOD("media_type"), &WebspaceManifest::media_type);
}

String WebspaceManifest::media_type() {
    return core::kManifestMediaType;
}

Dictionary WebspaceManifest::parse(const godot::PackedByteArray& bytes, const String& manifest_url) {
    Dictionary out;
    core::UrlError ue = core::UrlError::None;
    auto base = core::Url::parse(to_std(manifest_url), &ue);
    if (!base) {
        out["ok"] = false;
        out["error"] = "invalid_field";
        out["message"] = to_godot(std::string("manifest URL: ") + core::to_string(ue));
        return out;
    }
    auto r = core::Manifest::parse({bytes.ptr(), static_cast<size_t>(bytes.size())}, *base);
    out["ok"] = r.ok();
    out["error"] = error_code(r.error);
    out["message"] = to_godot(r.message);
    if (!r.ok()) return out;

    out["manifest"] = manifest_to_dict(*r.manifest);
    return out;
}

void WebspaceGlb::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspaceGlb", D_METHOD("uses_meshopt", "bytes"), &WebspaceGlb::uses_meshopt);
    godot::ClassDB::bind_static_method("WebspaceGlb", D_METHOD("decompress", "bytes"), &WebspaceGlb::decompress);
    godot::ClassDB::bind_static_method("WebspaceGlb", D_METHOD("srgb_colors", "linear"), &WebspaceGlb::srgb_colors);
}

godot::PackedColorArray WebspaceGlb::srgb_colors(const godot::PackedColorArray& linear) {
    godot::PackedColorArray out = linear;
    godot::Color* c = out.ptrw();
    for (int64_t i = 0; i < out.size(); ++i) {
        // A cube's corners come one after the other and mostly share a colour.
        c[i] = i > 0 && linear[i] == linear[i - 1] ? c[i - 1] : c[i].linear_to_srgb();
    }
    return out;
}

bool WebspaceGlb::uses_meshopt(const godot::PackedByteArray& bytes) {
    return core::glb_uses_meshopt({bytes.ptr(), static_cast<size_t>(bytes.size())});
}

Dictionary WebspaceGlb::decompress(const godot::PackedByteArray& bytes) {
    Dictionary out;
    const core::GlbResult r = core::glb_decompress({bytes.ptr(), static_cast<size_t>(bytes.size())});
    out["ok"] = r.ok;
    out["error"] = to_godot(r.error);
    godot::PackedByteArray data;
    if (r.ok) {
        data.resize(static_cast<int64_t>(r.bytes.size()));
        if (!r.bytes.empty()) std::memcpy(data.ptrw(), r.bytes.data(), r.bytes.size());
    }
    out["bytes"] = data;
    return out;
}

void WebspaceAvatar::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspaceAvatar", D_METHOD("inspect", "bytes"), &WebspaceAvatar::inspect);
}

Dictionary WebspaceAvatar::inspect(const godot::PackedByteArray& bytes) {
    const core::AvatarInfo info = core::inspect_avatar({bytes.ptr(), static_cast<size_t>(bytes.size())});
    Dictionary out;
    out["ok"] = info.ok;
    out["error"] = to_godot(info.error);
    out["format"] = to_godot(info.format);
    out["title"] = to_godot(info.title);
    out["author"] = to_godot(info.author);
    out["skinned"] = info.skinned;
    out["fits"] = info.fits();
    Array measures;
    for (const auto& m : info.measures) {
        Dictionary d;
        d["key"] = to_godot(m.key);
        d["value"] = static_cast<int64_t>(m.value);
        d["limit"] = static_cast<int64_t>(m.limit);
        measures.append(d);
    }
    out["measures"] = measures;
    Dictionary humanoid;
    for (const auto& [name, node] : info.humanoid) humanoid[to_godot(name)] = node;
    out["humanoid"] = humanoid;
    godot::PackedStringArray names;
    for (const auto& n : info.node_names) names.append(to_godot(n));
    out["node_names"] = names;
    Array springs;
    for (const auto& s : info.springs) {
        Dictionary d;
        godot::PackedInt32Array joints;
        for (int j : s.joints) joints.append(j);
        d["joints"] = joints;
        d["stiffness"] = s.stiffness;
        d["gravity"] = s.gravity;
        d["gravity_dir"] = godot::Vector3(s.gravity_dir[0], s.gravity_dir[1], s.gravity_dir[2]);
        d["drag"] = s.drag;
        d["radius"] = s.radius;
        springs.append(d);
    }
    out["springs"] = springs;
    return out;
}

}  // namespace webspace

namespace webspace {

namespace {

godot::Array pane_blocks(const std::vector<core::PaneBlock>& blocks) {
    godot::Array out;
    for (const auto& b : blocks) {
        Dictionary d;
        d["kind"] = godot::String(core::to_string(b.kind));
        d["text"] = to_godot(b.text);
        d["name"] = to_godot(b.name);
        d["value"] = to_godot(b.value);
        d["selected"] = to_godot(b.selected);
        d["correct"] = to_godot(b.correct);
        godot::PackedStringArray items;
        for (const auto& i : b.items) items.append(to_godot(i));
        d["items"] = items;
        godot::PackedStringArray titles;
        for (const auto& t : b.titles) titles.append(to_godot(t));
        d["titles"] = titles;
        d["children"] = pane_blocks(b.children);
        d["number"] = b.number;
        d["low"] = b.low;
        d["high"] = b.high;
        godot::PackedStringArray pad;
        for (const auto& p : b.pad) pad.append(to_godot(p));
        d["pad"] = pad;
        d["align"] = to_godot(b.align);
        d["width"] = b.width;
        d["style"] = to_godot(b.style);
        d["gap"] = to_godot(b.gap);
        d["valign"] = to_godot(b.valign);
        d["if"] = to_godot(b.when);
        d["enabled"] = to_godot(b.enabled);
        d["pin"] = to_godot(b.pin);
        out.append(d);
    }
    return out;
}

}  // namespace

void WebspacePane::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspacePane", D_METHOD("parse", "bytes"), &WebspacePane::parse);
}

Dictionary WebspacePane::parse(const godot::PackedByteArray& bytes) {
    const core::PaneParseResult r = core::parse_pane_document({bytes.ptr(), static_cast<size_t>(bytes.size())});
    Dictionary out;
    out["ok"] = r.ok();
    out["error"] = godot::String(core::to_string(r.error));
    out["message"] = to_godot(r.message);
    godot::PackedStringArray problems;
    for (const auto& p : r.problems) problems.append(to_godot(p));
    out["problems"] = problems;
    if (r.ok()) {
        const core::PaneDocument& doc = *r.document;
        Dictionary d;
        d["width"] = doc.width;
        d["height"] = doc.height;
        d["pixels_per_metre"] = doc.pixels_per_metre;
        d["texture"] = godot::Vector2i(doc.texture_width(), doc.texture_height());
        d["title"] = to_godot(doc.title);
        d["gap"] = to_godot(doc.gap);
        d["blocks"] = pane_blocks(doc.blocks);
        out["document"] = d;
    }
    return out;
}

}  // namespace webspace
