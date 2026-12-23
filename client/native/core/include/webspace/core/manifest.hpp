#pragma once
// space.json v1 (spec: "Manifest (space.json, v1)").
//
// Manifest::parse() reads untrusted bytes: it enforces the 256 KB cap before
// parsing, checks every field it uses, resolves every URL against the
// manifest's own URL, and refuses assets from origins the manifest does not
// list in assetOrigins. Unknown fields are ignored so newer manifests load.

#include <array>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

#include "webspace/core/url.hpp"
#include "webspace/core/version.hpp"
#include "webspace/proto/contract_generated.h"

namespace webspace::core {

inline constexpr const char* kManifestFormat = "webspace/1";
inline constexpr const char* kManifestMediaType = "application/webspace+json";
// Chunk streaming radii (metres from the chunk's box). A chunk without
// "load" streams in at contract::kDefaultChunkLoad; without "free" it is freed at
// load * contract::kChunkFreeFactor, so it does not flicker at the edge.

enum class ManifestError {
    None,
    TooLarge,  // over contract::kMaxManifestBytes
    InvalidJson,
    NotAManifest,  // JSON, but not a webspace manifest (no or unknown format)
    UpdateNeeded,  // a newer format or minClient than this client
    MissingField,
    InvalidField,
    OriginNotAllowed,  // an asset on an origin not in assetOrigins
};

const char* to_string(ManifestError e);

enum class DeviceTier { Mobile, Desktop };

struct ManifestAsset {
    Url url;             // absolute, resolved against the manifest URL
    std::string sha256;  // lower-case hex, or empty when the manifest gives none
    uint64_t bytes = 0;  // 0 when unknown
};

struct ManifestChunk {
    std::string id;
    ManifestAsset asset;
    std::array<double, 3> min{};
    std::array<double, 3> max{};
    // Streaming radii, resolved: free >= load always.
    double load = contract::kDefaultChunkLoad;
    double free = contract::kDefaultChunkLoad * contract::kChunkFreeFactor;
    // Ids of coarser chunks this one stands in for: they are hidden while
    // every chunk covering them is in the scene (a near district hides the
    // mid-ring tile drawn in its place). Every id exists; no cycles.
    std::vector<std::string> covers;
};

// How a space asks to be lit and drawn (environment.sky_colors, sun,
// ambient, fog, edges). Every part is optional: an unset field keeps the
// client's default. Colours are "#rrggbb" in lower case, or empty.
struct Look {
    struct SkyColors {
        std::string top, horizon, ground;
    } sky_colors;
    struct Sun {
        std::optional<double> yaw;        // degrees about +Y; 0 = light travels towards -Z
        std::optional<double> elevation;  // degrees above the horizon, 0..90
        std::string color;
        std::optional<double> energy;  // 0..16
        std::optional<bool> shadows;
    } sun;
    struct Ambient {
        std::string color;
        std::optional<double> energy;  // 0..16
    } ambient;
    struct Fog {
        std::string color;
        std::optional<double> density;  // 0..1, 0 = no fog
    } fog;
    // environment.weather (0.4.0): rain falling (0..1, 0 = dry), how wet
    // the ground looks (0..1, shinier and with ripples on water), and the
    // wind that slants the rain (m/s, and degrees about +Y; 0 blows
    // towards -Z, like sun.yaw).
    struct Weather {
        std::optional<double> rain;
        std::optional<double> wet;
        std::optional<double> wind;
        std::optional<double> wind_yaw;
    } weather;
    // "crisp" asks for anti-aliased hard edges (voxel spaces), "smooth" or
    // empty for the default. Other values are ignored (newer manifests).
    std::string edges;
};

// environment.skybox: the app's sky shader (presets, clouds, horizon,
// time of day) and image skies (one panorama or six cubemap faces). It is a
// separate object because v0.1 apps refuse a manifest whose environment.sky
// is not a string; they skip skybox and draw their old gradient. A preset
// or horizon this client does not know is left empty (newer manifests).
struct Skybox {
    std::string preset;  // day, pastel, sunset, night, overcast, or empty
    struct Clouds {
        std::optional<double> cover;  // 0..1
        std::optional<double> speed;  // 0..10, 1 = a gentle breeze
        std::string color;
    } clouds;
    std::string horizon;                  // hills, city, trees, none, or empty
    std::string skyline;                  // megacity (0.4.0: draws over a "city" horizon), or empty
    std::optional<double> hour;           // 0..24, where the sun (and moon) stand
    std::optional<double> cycle_minutes;  // 0..1440; above 0, a day lasts this long
};

// A space this one was remixed from. `address` has no scheme
// ("make.example.org/garden"), or is empty.
struct ManifestCredit {
    std::string title;
    std::string by;
    std::string address;
};

struct Manifest {
    Url url;  // where the manifest came from (after redirects)
    std::string title;
    std::string description;
    std::vector<ManifestCredit> credits;  // the newest first
    std::optional<Url> thumbnail;
    ManifestAsset scene;  // mobile, or the only scene
    std::optional<ManifestAsset> scene_desktop;
    std::vector<ManifestChunk> chunks;
    std::string spawn;
    double gravity = -9.81;
    // The sky image to show: environment.skybox.image if given, else the
    // v0.1 environment.sky. Empty when sky_faces is set.
    std::optional<Url> sky;
    // environment.skybox.cubemap: six faces, +X -X +Y -Y +Z -Z (or none).
    std::vector<Url> sky_faces;
    std::optional<Skybox> skybox;
    // The space's UI accent colour, "#rrggbb" (lower case), or empty. The
    // client checks it for contrast and the person can turn it off.
    std::string accent;
    Look look;
    // Session API of the space's room (wsd injects "realtime": {"session":
    // "/api/session"}); none = single-player. Same origin as url.
    std::optional<Url> realtime_session;
    // Space logic's public file (v0.2, "logic": "logic.json", docs/logic.md),
    // on the manifest's own origin: the room that runs its rules is there.
    // A logic key the app cannot use (not a string, another origin) is left
    // out, and the space loads without logic, as rules problems do.
    std::optional<Url> logic;
    std::string auth_mode = "open";
    std::vector<std::string> asset_origins;  // normalised origins
    Version min_client{0, 0, 0};

    // The scene for a device tier: desktop falls back to the mobile scene.
    const ManifestAsset& scene_for(DeviceTier tier) const {
        return (tier == DeviceTier::Desktop && scene_desktop) ? *scene_desktop : scene;
    }

    // True for the manifest's own origin and the listed assetOrigins.
    bool allows_origin(const Url& u) const;

    struct Result;
    // Parses and validates. On failure the result holds the error and a
    // message naming the field.
    static Result parse(std::span<const uint8_t> bytes, const Url& manifest_url, Version client = version_numbers());
};

struct Manifest::Result {
    std::optional<Manifest> manifest;
    ManifestError error = ManifestError::None;
    std::string message;
    bool ok() const { return manifest.has_value(); }
};

// Parses "1.2.3" (missing parts are 0). False for anything else.
bool parse_version(std::string_view s, Version& out);
int compare(const Version& a, const Version& b);

}  // namespace webspace::core
