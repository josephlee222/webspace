#pragma once
// Space logic as the room sends it (protocol v3, docs/logic.md): LogicState
// and LogicEffect decoded on the room thread into plain structs, JSON values
// parsed there too, so the main thread only copies them into Variants.

#include <array>
#include <cstdint>
#include <memory>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace webspace::core {

// A parsed JSON value (a variable or pane data). A Map's entries are
// keys[i] -> items[i], in the text's order.
struct JsonValue {
    enum class Kind : uint8_t { Null, Bool, Number, Text, List, Map };
    Kind kind = Kind::Null;
    bool boolean = false;
    double number = 0;
    // A Number written without a fraction or exponent ("3", not "3.0"),
    // exactly in `whole`: JSON writers that keep Python's int and float
    // apart (voxspace.json) need the difference.
    bool integer = false;
    int64_t whole = 0;
    std::string text;
    std::vector<JsonValue> items;   // List items, Map values
    std::vector<std::string> keys;  // Map keys

    // Parses text; anything malformed, deeper than kMaxDepth or longer than
    // kMaxBytes is Null.
    static JsonValue parse(std::string_view json);
    static JsonValue parse(std::string_view json, size_t max_bytes, int max_depth);
    static constexpr int kMaxDepth = 32;
    static constexpr size_t kMaxBytes = 64 * 1024;
};

struct LogicNamed {
    std::string name;
    JsonValue value;
};

struct LogicPlayerVars {
    uint32_t id = 0;
    std::vector<LogicNamed> vars;
};

struct LogicMachineState {
    std::string name;
    std::string state;
};

// Times are on the server clock, Unix microseconds.
struct LogicTimerState {
    std::string name;
    bool running = false;
    uint64_t end_us = 0;
};

struct LogicThingState {
    std::string name;
    bool visible = true;
    bool has_pos = false;
    float pos[3] = {0, 0, 0};
    float move_seconds = 0;
    uint64_t move_start_us = 0;
    std::string anim;
    bool loop = false;
    uint64_t anim_start_us = 0;
};

struct LogicLightState {
    std::string name;
    bool on = true;
    std::string color;  // "#rrggbb" or "" for the scene's
    float energy = -1;  // < 0: the scene's
};

// Protocol version 4: a portal open or closed (logic.json portals).
struct LogicPortalState {
    std::string name;
    bool active = true;
};

// Protocol version 4: an NPC (logic.json npcs). It stands at pos, or walks
// route (the points after pos) from route_start_us at speed; gesture and
// say started at their times (server clock, microseconds).
struct LogicNpcState {
    std::string name;
    bool visible = true;
    std::string avatar;  // "" keeps logic.json's
    float pos[3] = {0, 0, 0};
    float yaw = 0;  // degrees, 0 looks towards -Z
    std::vector<std::array<float, 3>> route;
    uint64_t route_start_us = 0;
    float speed = 0;
    std::string gesture;
    uint64_t gesture_start_us = 0;
    std::string say;
    uint64_t say_start_us = 0;
};

// Protocol version 4: a prop set's items (logic.json sets): all of them when
// full, else the ones that changed.
struct LogicSetItemState {
    uint32_t index = 0;
    std::string model;  // "" shows nothing
    std::string label;
};

struct LogicSetState {
    std::string name;
    bool full = false;
    std::vector<LogicSetItemState> items;
};

struct LogicPaneState {
    std::string name;
    bool visible = false;
    bool personal = false;
    std::vector<LogicNamed> data;
};

// Protocol 5: a build canvas (docs/logic.md "Canvases"). cells holds every
// cell (decoded from the wire's runs) when has_cells; otherwise only the
// flags changed.
struct LogicCanvasState {
    std::string name;
    uint32_t rev = 0;
    std::array<int, 3> size{0, 0, 0};
    bool has_cells = false;
    std::vector<uint8_t> cells;
    bool can_build = false;
    bool mine = false;
    std::string ghost;
    std::string label;
    std::string owner;
};

// Protocol 5: edits one tick applied to a canvas (LogicCanvasBatch). edits
// stay packed (3 bytes each) for the app's canvas.
struct LogicCanvasBatchData {
    std::string canvas;
    uint32_t rev = 0;
    uint32_t by = 0;
    uint32_t seq = 0;
    std::vector<uint8_t> edits;
};

// A LogicState: everything (full) or what changed.
struct LogicUpdate {
    bool full = false;
    bool paused = false;
    std::vector<LogicNamed> vars;
    std::vector<LogicPlayerVars> players;
    std::vector<uint32_t> gone;
    std::vector<LogicMachineState> machines;
    std::vector<LogicTimerState> timers;
    std::vector<LogicThingState> things;
    std::vector<LogicLightState> lights;
    std::vector<LogicPaneState> panes;
    std::vector<LogicPortalState> portals;
    std::vector<LogicNpcState> npcs;
    std::vector<LogicSetState> sets;
    std::vector<LogicCanvasState> canvases;
};

enum class LogicEffectKind : uint8_t { Unknown, Toast, Chat, Sound, Teleport, Portal };

const char* to_string(LogicEffectKind k);

struct LogicEffectData {
    LogicEffectKind kind = LogicEffectKind::Unknown;
    std::string text;
    std::string name;
    std::string url;
};

enum class LogicInputKind : uint8_t { Interact = 1, PaneButton = 2, Build = 3 };

// What a client may send (the server's limits): names up to 64 bytes, a
// button value up to 64 bytes.
inline constexpr size_t kMaxLogicName = 64;
inline constexpr size_t kMaxLogicValue = 64;

struct LogicInputData {
    LogicInputKind kind = LogicInputKind::Interact;
    std::string target;
    std::string button;
    std::string value;
    // Protocol version 4: the prop set item pressed (target is the set); -1
    // for none.
    int32_t index = -1;
    // Protocol version 5, Build (target is the canvas): packed edits, 3
    // bytes each (canvas.hpp), at most kCanvasMaxEdits, and the app's
    // sequence number the room echoes.
    std::vector<uint8_t> edits;
    uint32_t seq = 0;
};

// Decodes a whole envelope frame (verified here) holding a LogicState or a
// LogicEffect; the other returns nullptr / false. Untrusted bytes: anything
// malformed decodes to nothing.
std::shared_ptr<const LogicUpdate> decode_logic_state(std::span<const uint8_t> frame);
bool decode_logic_effect(std::span<const uint8_t> frame, LogicEffectData& out);
// A LogicCanvasEdits frame; batches with malformed edits are left out.
bool decode_logic_canvas_edits(std::span<const uint8_t> frame, std::vector<LogicCanvasBatchData>& out);

}  // namespace webspace::core
