#pragma once
// RoomConnection: GDScript front of core::RoomClient + core::PresenceBuffer.
//
//   var room := RoomConnection.new()
//   room.start(session_url, "/plaza", seed, "Ada", "")
//   # every frame:
//   room.set_local_pose(pos, vel, rot, anim, flags); room.teleport_to(pos, rot)
//   for e in room.poll(): ...          # events, see poll()
//   for a in room.sample(): ...        # remote avatars, interpolated
//
// The room thread runs the session, socket and protocol (CLAUDE.md rule 4);
// the main thread only exchanges small messages with it under a mutex.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/quaternion.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <atomic>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "webspace/core/presence.hpp"
#include "webspace/core/room_client.hpp"

namespace webspace {

class GodotHttpTransport;
class GodotWsTransport;

class RoomConnection : public godot::RefCounted {
    GDCLASS(RoomConnection, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    RoomConnection();
    ~RoomConnection() override;

    // seed: the 32-byte identity secret for the session's origin.
    bool start(const godot::String& session_url, const godot::String& space_path, const godot::PackedByteArray& seed,
               const godot::String& name, const godot::String& avatar_url);
    void stop();
    bool is_running() const;
    // A custom avatar to share from the next start() (v0.2 M9.9): an
    // absolute file path (globalized user://) and its lowercase hex SHA-256;
    // empty strings share none. When the room's server shares avatars, the
    // file is uploaded at join and the Hello says "sha256:<hex>" instead of
    // start()'s avatar_url.
    void set_avatar_file(const godot::String& path, const godot::String& sha256);
    // Where this server shares avatars ("" when it does not): someone's
    // "sha256:<hex>" avatar is at get_avatars_url() + hex.
    godot::String get_avatars_url() const;
    // The room token of the last session (reports and moderation calls).
    godot::String get_session_token() const;
    // The space saves data for you (session answer "saves", v0.3 M15.14).
    bool get_space_saves() const;
    // What became of the custom avatar at the last join: {state: none |
    // unsupported | shared | refused | failed, message}.
    godot::Dictionary get_avatar_share() const;

    void set_local_pose(const godot::Vector3& position, const godot::Vector3& velocity,
                        const godot::Quaternion& rotation, int64_t anim, int64_t flags);
    // The local avatar jumped to `position` (spawn, portal, respawn,
    // teleport). The new pose and the teleport flag travel in one Input.
    void teleport_to(const godot::Vector3& position, const godot::Quaternion& rotation);
    void send_chat(const godot::String& text);
    void send_emote(int64_t id);
    void submit_password(const godot::String& password);
    // Space logic (protocol v3): kind "interact" (target = interactable) or
    // "pane_button" (target = pane, button, value). False when the room does
    // not speak logic or the press is malformed; the room may still refuse
    // it (an error event). `index` names a prop set's item (target = the
    // set; protocol 4), -1 for none.
    bool send_logic_input(const godot::String& kind, const godot::String& target, const godot::String& button,
                          const godot::String& value, int64_t index = -1);
    // Build canvases (protocol 5): packed edits (WebspaceCanvas.pack_edits,
    // 1 to 64) for `canvas`, with the app's sequence number the room echoes
    // in canvas_edits. False when the room is older or the edits malformed.
    bool send_build(const godot::String& canvas, const godot::PackedByteArray& edits, int64_t seq);
    // True once the room's Welcome said it speaks logic (v3 and up).
    bool has_logic() const;
    // True once the room's Welcome said it has build canvases (v5 and up).
    bool has_canvases() const;

    // Events since the last call, oldest first. Each is a Dictionary with
    // "type": state {state, message} | welcome {id, instance, tick_rate,
    // users} | join {user} | leave {id} | chat {id, text} | emote {id, emote}
    // | error {code, message} | kicked {code, message} | correction
    // {position, velocity, rotation, anim, flags} | logic {full, paused,
    // vars, players, gone, machines, timers, things, lights, panes,
    // personal} |
    // logic_effect {kind, text, name, url} | canvas_edits {batches: [{canvas,
    // rev, by, seq, edits: PackedByteArray}]} (protocol 5). A user is {id, name, avatar_url,
    // key}; welcome also has protocol. In logic, values are parsed JSON and
    // times are server-clock Unix milliseconds (get_server_time_ms): vars
    // {name: value}, players {id: {name: value}}, gone [id], machines {name:
    // state}, timers {name: {running, end_ms}}, things {name: {visible,
    // moved, position, move_seconds, move_start_ms, anim, loop,
    // anim_start_ms}}, lights {name: {on, color, energy (-1: the scene
    // value)}}, panes {name: {visible, data {key: value}}}, personal (this
    // client's own panes, same shape), canvases {name: {rev, size:
    // Vector3i, cells (PackedByteArray, only when replaced), can_build,
    // mine, ghost, label, owner}}. Only what changed, unless full.
    godot::Array poll();
    // Remote avatars now, interpolated: [{id, position, velocity, rotation,
    // anim, flags}], sorted by id.
    godot::Array sample();

    godot::String get_state() const;
    int64_t get_your_id() const;
    int64_t get_rtt_ms() const;
    // The room server's clock (Unix milliseconds), or 0 before the Welcome.
    // Everyone in a room reads the same time (the sky's day cycle).
    int64_t get_server_time_ms() const;
    godot::String get_public_key() const;
    // Traffic since start (debug menu): bytes_in, bytes_out, frames_in,
    // snapshots, late_snapshots, tick_rate.
    godot::Dictionary get_stats() const;
    // Debug tool: holds incoming snapshots back this long before they are
    // interpolated, as if the network were slower. 0 turns it off.
    void set_simulated_latency_ms(int64_t ms);
    int64_t get_simulated_latency_ms() const;

    // The app went to the background: leave the room if it stays there
    // longer than grace_ms (the room thread keeps time; the main loop may be
    // halted). resume() cancels that and returns true if the room was left,
    // so the caller joins again.
    void pause(int64_t grace_ms);
    bool resume();

    static godot::String public_key_of(const godot::PackedByteArray& seed);

private:
    void run();

    struct Mailbox {
        bool has_pose = false;
        core::Pose pose;
        bool teleport = false;
        std::vector<std::string> chats;
        std::vector<uint16_t> emotes;
        std::vector<core::LogicInputData> logic;
        bool has_password = false;
        std::string password;
    };
    struct Stamped {
        core::ResolvedSnapshot snap;
        int64_t arrival_us;
    };

    std::unique_ptr<GodotHttpTransport> http_;
    std::unique_ptr<GodotWsTransport> ws_;
    std::unique_ptr<core::RoomClient> client_;
    std::thread thread_;
    std::atomic<bool> quit_{false};
    std::atomic<int64_t> leave_at_us_{0};  // 0: not paused
    std::atomic<bool> left_paused_{false};

    mutable std::mutex mu_;
    Mailbox in_;
    std::vector<core::RoomEvent> events_;
    std::vector<Stamped> snaps_;
    core::RoomState state_ = core::RoomState::Idle;
    uint32_t your_id_ = 0;
    int rtt_ms_ = -1;
    int64_t clock_offset_us_ = 0;
    bool has_clock_ = false;
    uint8_t tick_rate_ = 20;
    uint16_t room_protocol_ = 0;
    core::RoomStats stats_;
    std::string key_;
    std::string avatars_url_;
    bool space_saves_ = false;
    std::string token_;  // the room token, for reports and moderation
    core::AvatarShare avatar_share_ = core::AvatarShare::None;
    std::string avatar_share_message_;
    std::string avatar_file_;  // main thread: for the next start()
    std::string avatar_sha_;

    core::PresenceBuffer presence_;  // main thread only
    std::vector<Stamped> delayed_;   // main thread only: held back by simulated latency
    int64_t latency_us_ = 0;
    std::vector<core::RemoteAvatar> scratch_;
};

}  // namespace webspace
