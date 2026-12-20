#pragma once
// RoomClient: one client's connection to a space's room (docs/realtime.md).
//
// It runs the session challenge, opens the socket, says Hello, applies
// delta snapshots, sends the local avatar at the tick rate, pings for clock
// sync, and reconnects with backoff when the connection drops. Everything
// happens in step(), called in a loop by one thread (the bindings' room
// thread); results come out through take_events() and take_snapshots().
// RoomClient is not thread-safe: the owner serialises access.

#include <array>
#include <atomic>
#include <cstdint>
#include <deque>
#include <filesystem>
#include <memory>
#include <string>
#include <vector>

#include "webspace/core/http.hpp"
#include "webspace/core/identity.hpp"
#include "webspace/core/logic.hpp"
#include "webspace/core/websocket.hpp"

namespace webspace::core {

struct RoomOptions {
    std::string session_url;  // absolute http(s) URL of the session API
    std::string space_path;   // "/plaza"
    std::string name;
    // What the Hello says when no custom avatar is shared: "builtin:<name>".
    std::string avatar_url;
    std::string client_version;
    // A custom avatar to share (v0.2 M9.9): its file and lowercase hex
    // SHA-256. When the server shares avatars, the client uploads the file
    // (a HEAD first, so each server gets it once) and the Hello says
    // "sha256:<hex>"; otherwise the Hello says avatar_url.
    std::filesystem::path avatar_file;
    std::string avatar_sha256;
};

// What became of RoomOptions' custom avatar at the last join.
enum class AvatarShare {
    None,         // no custom avatar to share
    Unsupported,  // this server does not share avatars
    Shared,       // others see it
    Refused,      // the server turned the file down (too large, over budget...)
    Failed,       // network trouble or an unreadable file; the next join tries again
};

const char* to_string(AvatarShare s);

// Avatar files the client will upload (the server's limit too).
inline constexpr uint64_t kMaxAvatarBytes = 8u << 20;

// Pose in metres, m/s and a unit quaternion (x, y, z, w).
struct Pose {
    std::array<float, 3> pos{};
    std::array<float, 3> vel{};
    std::array<float, 4> rot{0, 0, 0, 1};
    uint8_t anim = 0;
    uint8_t flags = 0;
};

struct RemoteAvatar {
    uint32_t id = 0;
    Pose pose;
};

// Everyone the client knows about at one server tick, dead-reckoned to it.
struct ResolvedSnapshot {
    uint32_t tick = 0;
    std::vector<RemoteAvatar> avatars;  // sorted by id
};

struct RoomUser {
    uint32_t id = 0;
    std::string name;
    std::string avatar_url;
    std::string key;
};

enum class RoomState {
    Idle,
    Authenticating,  // session challenge in progress
    Connecting,      // socket opening
    Joining,         // Hello sent, waiting for Welcome
    Joined,
    Waiting,        // backing off before reconnecting
    NeedsPassword,  // set_password() continues
    Stopped,        // gave up for good (kicked, banned, stop())
};

const char* to_string(RoomState s);

struct RoomEvent {
    enum class Type {
        State,
        Welcome,
        Join,
        Leave,
        Chat,
        Emote,
        Error,
        Kicked,
        Correction,
        Logic,
        LogicEffect,
        CanvasEdits
    };
    Type type = Type::State;
    RoomState state = RoomState::Idle;                 // State
    uint32_t id = 0;                                   // Welcome: your id; Leave/Chat/Emote: user
    int code = 0;                                      // Error: ErrorCode; Kicked: KickReason; Emote: emote id
    std::string text;                                  // Chat text, Error/Kicked/State message
    std::vector<RoomUser> users;                       // Welcome: everyone (you included); Join: the newcomer
    Pose pose;                                         // Correction: where the server has you
    uint16_t instance = 0;                             // Welcome
    uint8_t tick_rate = 0;                             // Welcome
    uint16_t protocol = 0;                             // Welcome: the version the room speaks with this client
    std::shared_ptr<const LogicUpdate> logic;          // Logic (shared: never copied on the way out)
    LogicEffectData effect;                            // LogicEffect
    std::vector<LogicCanvasBatchData> canvas_batches;  // CanvasEdits (protocol 5)
};

// Traffic counters for the debug menu (since start).
struct RoomStats {
    uint64_t bytes_in = 0;
    uint64_t bytes_out = 0;
    uint64_t frames_in = 0;
    uint64_t snapshots = 0;
    // Snapshots that came more than two ticks after the one before.
    uint64_t late_snapshots = 0;
};

class RoomClient {
public:
    // Times are a monotonic clock in microseconds (any epoch).
    RoomClient(HttpTransport& http, WsTransport& ws, const Identity::Seed& seed, RoomOptions options);
    ~RoomClient();

    void step(int64_t now_us);

    void set_local(const Pose& pose);  // latest local avatar state
    // Moves the local avatar to `pose` by teleport: the pose and the flag go
    // out in the same Input, so the room never sees the jump unflagged.
    void teleport_to(const Pose& pose);
    void chat(const std::string& text);  // trimmed by the server to 500 characters
    void emote(uint16_t id);
    // Space logic (protocol v3): a press for the room. Refused (false) when
    // the room does not speak logic, the names are too long or too many
    // presses wait already; the room rate-limits them too.
    bool logic_input(const LogicInputData& in);
    void set_password(const std::string& password);  // after NeedsPassword
    // Thread-safe: may be called while step() blocks on the session request.
    void stop();

    std::vector<RoomEvent> take_events();
    std::vector<ResolvedSnapshot> take_snapshots();

    RoomState state() const { return state_; }
    uint32_t your_id() const { return your_id_; }
    int rtt_ms() const { return rtt_us_ < 0 ? -1 : static_cast<int>(rtt_us_ / 1000); }
    // Server clock (Unix microseconds) minus local clock, from the best Ping,
    // or the Welcome until the first Pong.
    int64_t clock_offset_us() const { return offset_us_; }
    // True once the Welcome or a Pong gave the server's clock.
    bool has_clock() const { return has_clock_; }
    uint8_t tick_rate() const { return tick_rate_; }
    // The protocol version of the room's last Welcome (0 before; 2 for v0.1
    // servers): logic needs 3.
    uint16_t room_protocol() const { return room_protocol_; }
    const std::string& public_key() const { return key_text_; }
    const RoomStats& stats() const { return stats_; }
    // Where this server shares avatars ("" when it does not), from the last
    // session: others' "sha256:<hex>" avatars are at avatars_url() + hex.
    const std::string& avatars_url() const { return avatars_url_; }
    AvatarShare avatar_share() const { return avatar_share_; }
    // The last session's room token, for the server's in-room HTTP calls
    // (reports and moderation, v0.3 M15-C); "" before the first session.
    const std::string& session_token() const;
    // The last session said this space saves data for you ("saves").
    bool space_saves() const { return space_saves_; }
    // Why the avatar was not shared (Refused / Failed).
    const std::string& avatar_share_message() const { return avatar_share_message_; }
    // The protocol version this client speaks (proto ProtocolVersion::Current).
    static int protocol_version();
    // The first protocol version with space logic.
    static constexpr uint16_t kLogicProtocol = 3;
    // The first protocol version with build canvases (LogicInputKind::Build).
    static constexpr uint16_t kCanvasProtocol = 5;

    // Reconnect delay after the n-th failure in a row (1 s doubling to 30 s).
    static int64_t backoff_us(int failures);

private:
    struct Impl;
    void set_state(RoomState s, const std::string& message = {});
    void authenticate();
    void share_avatar();
    void handle_frame(const std::vector<uint8_t>& frame, int64_t now_us);
    void send_input(int64_t now_us);
    void send_ping(int64_t now_us);
    void drop_connection(const std::string& why, bool retry, int64_t now_us);
    void send_frame(const uint8_t* data, size_t size);
    void count_snapshot(int64_t now_us);

    HttpTransport& http_;
    WsTransport& ws_;
    Identity identity_;
    std::string key_text_;
    RoomOptions opt_;
    std::string password_;
    std::unique_ptr<Impl> impl_;

    std::atomic<bool> stop_{false};
    RoomState state_ = RoomState::Idle;
    int failures_ = 0;
    int64_t wait_until_us_ = 0;
    int64_t phase_start_us_ = 0;
    int64_t last_rx_us_ = 0;
    int64_t next_input_us_ = 0;
    int64_t next_ping_us_ = 0;
    int64_t rtt_us_ = -1;
    int64_t offset_us_ = 0;
    bool has_clock_ = false;
    uint32_t your_id_ = 0;
    uint8_t tick_rate_ = 20;
    uint32_t seq_ = 0;
    bool has_local_ = false;
    bool teleport_ = false;
    Pose local_;
    std::vector<std::string> outbox_chat_;
    std::vector<uint16_t> outbox_emote_;
    std::vector<LogicInputData> outbox_logic_;
    uint16_t room_protocol_ = 0;
    std::vector<RoomEvent> events_;
    std::vector<ResolvedSnapshot> snapshots_;
    RoomStats stats_;
    int64_t last_snapshot_us_ = -1;
    std::string avatars_url_;
    bool space_saves_ = false;
    std::string hello_avatar_;  // what the Hello says
    AvatarShare avatar_share_ = AvatarShare::None;
    std::string avatar_share_message_;
};

}  // namespace webspace::core
