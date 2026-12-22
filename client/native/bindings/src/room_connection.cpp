#include "room_connection.hpp"

#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <filesystem>

#include "core_bindings.hpp"
#include "godot_http.hpp"
#include "godot_websocket.hpp"
#include "webspace/core/canvas.hpp"
#include "webspace/core/identity.hpp"
#include "webspace/core/version.hpp"
#include "webspace/proto/contract_generated.h"

namespace webspace {

using godot::Array;
using godot::Dictionary;
using godot::String;

namespace {

int64_t now_us() {
    return std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch())
        .count();
}

bool seed_of(const godot::PackedByteArray& bytes, core::Identity::Seed& seed) {
    if (bytes.size() != 32) return false;
    std::memcpy(seed.data(), bytes.ptr(), 32);
    return true;
}

godot::Vector3 v3(const std::array<float, 3>& a) {
    return {a[0], a[1], a[2]};
}
godot::Quaternion quat(const std::array<float, 4>& q) {
    return {q[0], q[1], q[2], q[3]};
}

Dictionary pose_dict(const core::Pose& p) {
    Dictionary d;
    d["position"] = v3(p.pos);
    d["velocity"] = v3(p.vel);
    d["rotation"] = quat(p.rot);
    d["anim"] = p.anim;
    d["flags"] = p.flags;
    return d;
}

// Whole numbers come out as int, so "{score}" shows 100, not 100.0.
godot::Variant json_variant(const core::JsonValue& v) {
    using K = core::JsonValue::Kind;
    switch (v.kind) {
        case K::Null:
            break;
        case K::Bool:
            return v.boolean;
        case K::Number:
            if (std::abs(v.number) < 9.0e15 && v.number == std::floor(v.number)) {
                return static_cast<int64_t>(v.number);
            }
            return v.number;
        case K::Text:
            return to_godot(v.text);
        case K::List: {
            Array a;
            for (const auto& item : v.items) a.push_back(json_variant(item));
            return a;
        }
        case K::Map: {
            Dictionary d;
            for (size_t i = 0; i < v.keys.size() && i < v.items.size(); ++i) {
                d[to_godot(v.keys[i])] = json_variant(v.items[i]);
            }
            return d;
        }
    }
    return {};
}

Dictionary named_dict(const std::vector<core::LogicNamed>& vs) {
    Dictionary d;
    for (const auto& v : vs) d[to_godot(v.name)] = json_variant(v.value);
    return d;
}

int64_t ms_of(uint64_t us) {
    return static_cast<int64_t>(us / 1000);
}

Dictionary logic_dict(const core::LogicUpdate& u) {
    Dictionary d;
    d["type"] = "logic";
    d["full"] = u.full;
    d["paused"] = u.paused;
    d["vars"] = named_dict(u.vars);
    Dictionary players;
    for (const auto& p : u.players) players[p.id] = named_dict(p.vars);
    d["players"] = players;
    Array gone;
    for (const uint32_t id : u.gone) gone.push_back(id);
    d["gone"] = gone;
    Dictionary machines;
    for (const auto& m : u.machines) machines[to_godot(m.name)] = to_godot(m.state);
    d["machines"] = machines;
    Dictionary timers;
    for (const auto& t : u.timers) {
        Dictionary td;
        td["running"] = t.running;
        td["end_ms"] = ms_of(t.end_us);
        timers[to_godot(t.name)] = td;
    }
    d["timers"] = timers;
    Dictionary things;
    for (const auto& t : u.things) {
        Dictionary td;
        td["visible"] = t.visible;
        td["moved"] = t.has_pos;
        td["position"] = godot::Vector3(t.pos[0], t.pos[1], t.pos[2]);
        td["move_seconds"] = t.move_seconds;
        td["move_start_ms"] = ms_of(t.move_start_us);
        td["anim"] = to_godot(t.anim);
        td["loop"] = t.loop;
        td["anim_start_ms"] = ms_of(t.anim_start_us);
        things[to_godot(t.name)] = td;
    }
    d["things"] = things;
    Dictionary lights;
    for (const auto& l : u.lights) {
        Dictionary ld;
        ld["on"] = l.on;
        ld["color"] = to_godot(l.color);
        ld["energy"] = l.energy;
        lights[to_godot(l.name)] = ld;
    }
    d["lights"] = lights;
    Dictionary portals;  // protocol 4: name -> open
    for (const auto& p : u.portals) portals[to_godot(p.name)] = p.active;
    d["portals"] = portals;
    Dictionary npcs;  // protocol 4: name -> state (times in ms on the server clock)
    for (const auto& n : u.npcs) {
        Dictionary nd;
        nd["visible"] = n.visible;
        nd["avatar"] = to_godot(n.avatar);
        nd["position"] = godot::Vector3(n.pos[0], n.pos[1], n.pos[2]);
        nd["yaw"] = n.yaw;
        godot::PackedVector3Array route;
        for (const auto& p : n.route) route.push_back(godot::Vector3(p[0], p[1], p[2]));
        nd["route"] = route;
        nd["route_start_ms"] = ms_of(n.route_start_us);
        nd["speed"] = n.speed;
        nd["gesture"] = to_godot(n.gesture);
        nd["gesture_start_ms"] = ms_of(n.gesture_start_us);
        nd["say"] = to_godot(n.say);
        nd["say_start_ms"] = ms_of(n.say_start_us);
        npcs[to_godot(n.name)] = nd;
    }
    d["npcs"] = npcs;
    Dictionary sets;  // protocol 4: name -> {full, items: index -> {model, label}}
    for (const auto& s : u.sets) {
        Dictionary items;
        for (const auto& it : s.items) {
            Dictionary id;
            id["model"] = to_godot(it.model);
            id["label"] = to_godot(it.label);
            items[static_cast<int64_t>(it.index)] = id;
        }
        Dictionary sd;
        sd["full"] = s.full;
        sd["items"] = items;
        sets[to_godot(s.name)] = sd;
    }
    d["sets"] = sets;
    Dictionary canvases;  // protocol 5: name -> {rev, size, cells?, can_build, mine, ghost, label, owner}
    for (const auto& c : u.canvases) {
        Dictionary cd;
        cd["rev"] = static_cast<int64_t>(c.rev);
        cd["size"] = godot::Vector3i(c.size[0], c.size[1], c.size[2]);
        if (c.has_cells) {
            godot::PackedByteArray cells;
            cells.resize(static_cast<int64_t>(c.cells.size()));
            std::memcpy(cells.ptrw(), c.cells.data(), c.cells.size());
            cd["cells"] = cells;
        }
        cd["can_build"] = c.can_build;
        cd["mine"] = c.mine;
        cd["ghost"] = to_godot(c.ghost);
        cd["label"] = to_godot(c.label);
        cd["owner"] = to_godot(c.owner);
        canvases[to_godot(c.name)] = cd;
    }
    d["canvases"] = canvases;
    // A pane can be public and, for this client, personal at once (the
    // quiz board and your own answer sheet): two dictionaries by name.
    Dictionary panes;
    Dictionary personal;
    for (const auto& p : u.panes) {
        Dictionary pd;
        pd["visible"] = p.visible;
        pd["data"] = named_dict(p.data);
        (p.personal ? personal : panes)[to_godot(p.name)] = pd;
    }
    d["panes"] = panes;
    d["personal"] = personal;
    return d;
}

Dictionary user_dict(const core::RoomUser& u) {
    Dictionary d;
    d["id"] = u.id;
    d["name"] = to_godot(u.name);
    d["avatar_url"] = to_godot(u.avatar_url);
    d["key"] = to_godot(u.key);
    return d;
}

Dictionary event_dict(const core::RoomEvent& e) {
    using T = core::RoomEvent::Type;
    Dictionary d;
    switch (e.type) {
        case T::State:
            d["type"] = "state";
            d["state"] = core::to_string(e.state);
            d["message"] = to_godot(e.text);
            break;
        case T::Welcome: {
            d["type"] = "welcome";
            d["id"] = e.id;
            d["instance"] = e.instance;
            d["tick_rate"] = e.tick_rate;
            d["protocol"] = e.protocol;
            Array users;
            for (const auto& u : e.users) users.push_back(user_dict(u));
            d["users"] = users;
            break;
        }
        case T::Join:
            d["type"] = "join";
            d["user"] = e.users.empty() ? Dictionary() : user_dict(e.users.front());
            break;
        case T::Leave:
            d["type"] = "leave";
            d["id"] = e.id;
            break;
        case T::Chat:
            d["type"] = "chat";
            d["id"] = e.id;
            d["text"] = to_godot(e.text);
            break;
        case T::Emote:
            d["type"] = "emote";
            d["id"] = e.id;
            d["emote"] = e.code;
            break;
        case T::Error:
            d["type"] = "error";
            d["code"] = e.code;
            d["message"] = to_godot(e.text);
            break;
        case T::Kicked:
            d["type"] = "kicked";
            d["code"] = e.code;
            d["message"] = to_godot(e.text);
            break;
        case T::Correction:
            d = pose_dict(e.pose);
            d["type"] = "correction";
            break;
        case T::Logic:
            if (e.logic) d = logic_dict(*e.logic);
            break;
        case T::LogicEffect:
            d["type"] = "logic_effect";
            d["kind"] = core::to_string(e.effect.kind);
            d["text"] = to_godot(e.effect.text);
            d["name"] = to_godot(e.effect.name);
            d["url"] = to_godot(e.effect.url);
            break;
        case T::CanvasEdits: {
            d["type"] = "canvas_edits";
            Array batches;
            for (const auto& b : e.canvas_batches) {
                Dictionary bd;
                bd["canvas"] = to_godot(b.canvas);
                bd["rev"] = static_cast<int64_t>(b.rev);
                bd["by"] = static_cast<int64_t>(b.by);
                bd["seq"] = static_cast<int64_t>(b.seq);
                godot::PackedByteArray edits;
                edits.resize(static_cast<int64_t>(b.edits.size()));
                if (!b.edits.empty()) std::memcpy(edits.ptrw(), b.edits.data(), b.edits.size());
                bd["edits"] = edits;
                batches.push_back(bd);
            }
            d["batches"] = batches;
            break;
        }
    }
    return d;
}

}  // namespace

void RoomConnection::_bind_methods() {
    using godot::ClassDB;
    using godot::D_METHOD;
    ClassDB::bind_method(D_METHOD("start", "session_url", "space_path", "seed", "name", "avatar_url"),
                         &RoomConnection::start);
    ClassDB::bind_method(D_METHOD("stop"), &RoomConnection::stop);
    ClassDB::bind_method(D_METHOD("set_avatar_file", "path", "sha256"), &RoomConnection::set_avatar_file);
    ClassDB::bind_method(D_METHOD("get_avatars_url"), &RoomConnection::get_avatars_url);
    ClassDB::bind_method(D_METHOD("get_space_saves"), &RoomConnection::get_space_saves);
    ClassDB::bind_method(D_METHOD("get_avatar_share"), &RoomConnection::get_avatar_share);
    ClassDB::bind_method(D_METHOD("get_session_token"), &RoomConnection::get_session_token);
    ClassDB::bind_method(D_METHOD("is_running"), &RoomConnection::is_running);
    ClassDB::bind_method(D_METHOD("set_local_pose", "position", "velocity", "rotation", "anim", "flags"),
                         &RoomConnection::set_local_pose);
    ClassDB::bind_method(D_METHOD("teleport_to", "position", "rotation"), &RoomConnection::teleport_to);
    ClassDB::bind_method(D_METHOD("send_chat", "text"), &RoomConnection::send_chat);
    ClassDB::bind_method(D_METHOD("send_emote", "id"), &RoomConnection::send_emote);
    ClassDB::bind_method(D_METHOD("submit_password", "password"), &RoomConnection::submit_password);
    ClassDB::bind_method(D_METHOD("send_logic_input", "kind", "target", "button", "value", "index"),
                         &RoomConnection::send_logic_input, DEFVAL(String()), DEFVAL(String()), DEFVAL(-1));
    ClassDB::bind_method(D_METHOD("has_logic"), &RoomConnection::has_logic);
    ClassDB::bind_method(D_METHOD("send_build", "canvas", "edits", "seq"), &RoomConnection::send_build);
    ClassDB::bind_method(D_METHOD("has_canvases"), &RoomConnection::has_canvases);
    ClassDB::bind_method(D_METHOD("poll"), &RoomConnection::poll);
    ClassDB::bind_method(D_METHOD("sample"), &RoomConnection::sample);
    ClassDB::bind_method(D_METHOD("get_state"), &RoomConnection::get_state);
    ClassDB::bind_method(D_METHOD("get_your_id"), &RoomConnection::get_your_id);
    ClassDB::bind_method(D_METHOD("get_rtt_ms"), &RoomConnection::get_rtt_ms);
    ClassDB::bind_method(D_METHOD("get_server_time_ms"), &RoomConnection::get_server_time_ms);
    ClassDB::bind_method(D_METHOD("get_public_key"), &RoomConnection::get_public_key);
    ClassDB::bind_method(D_METHOD("get_stats"), &RoomConnection::get_stats);
    ClassDB::bind_method(D_METHOD("pause", "grace_ms"), &RoomConnection::pause);
    ClassDB::bind_method(D_METHOD("resume"), &RoomConnection::resume);
    ClassDB::bind_method(D_METHOD("set_simulated_latency_ms", "ms"), &RoomConnection::set_simulated_latency_ms);
    ClassDB::bind_method(D_METHOD("get_simulated_latency_ms"), &RoomConnection::get_simulated_latency_ms);
    ClassDB::bind_static_method("RoomConnection", D_METHOD("public_key_of", "seed"), &RoomConnection::public_key_of);
}

RoomConnection::RoomConnection() = default;

RoomConnection::~RoomConnection() {
    stop();
}

bool RoomConnection::start(const String& session_url, const String& space_path, const godot::PackedByteArray& seed,
                           const String& name, const String& avatar_url) {
    stop();
    core::Identity::Seed s{};
    if (!seed_of(seed, s)) return false;
    core::RoomOptions opt;
    opt.session_url = to_std(session_url);
    opt.space_path = to_std(space_path);
    opt.name = to_std(name);
    opt.avatar_url = to_std(avatar_url);
    opt.client_version = std::string(core::version()) + " (" + to_std(godot::OS::get_singleton()->get_name()) + ")";
    // u8path semantics: non-ASCII user folders on Windows.
    opt.avatar_file = std::filesystem::path(std::u8string(avatar_file_.begin(), avatar_file_.end()));
    opt.avatar_sha256 = avatar_sha_;

    http_ = std::make_unique<GodotHttpTransport>();
    http_->set_idle_timeout_ms(10000);
    ws_ = std::make_unique<GodotWsTransport>();
    client_ = std::make_unique<core::RoomClient>(*http_, *ws_, s, std::move(opt));
    {
        std::lock_guard lock(mu_);
        in_ = {};
        events_.clear();
        snaps_.clear();
        state_ = core::RoomState::Idle;
        your_id_ = 0;
        rtt_ms_ = -1;
        clock_offset_us_ = 0;
        has_clock_ = false;
        room_protocol_ = 0;
        stats_ = {};
        key_ = client_->public_key();
        avatars_url_.clear();
        space_saves_ = false;
        avatar_share_ = core::AvatarShare::None;
        avatar_share_message_.clear();
    }
    presence_.reset();
    delayed_.clear();
    quit_ = false;
    leave_at_us_ = 0;
    left_paused_ = false;
    thread_ = std::thread([this] { run(); });
    return true;
}

void RoomConnection::set_avatar_file(const String& path, const String& sha256) {
    avatar_file_ = to_std(path);
    avatar_sha_ = to_std(sha256);
}

godot::String RoomConnection::get_avatars_url() const {
    std::lock_guard lock(mu_);
    return to_godot(avatars_url_);
}

bool RoomConnection::get_space_saves() const {
    std::lock_guard lock(mu_);
    return space_saves_;
}

godot::String RoomConnection::get_session_token() const {
    std::lock_guard lock(mu_);
    return to_godot(token_);
}

godot::Dictionary RoomConnection::get_avatar_share() const {
    std::lock_guard lock(mu_);
    godot::Dictionary d;
    d["state"] = core::to_string(avatar_share_);
    d["message"] = to_godot(avatar_share_message_);
    return d;
}

void RoomConnection::stop() {
    if (!thread_.joinable()) return;
    quit_ = true;
    client_->stop();  // also cancels a session request in flight
    thread_.join();
    client_.reset();
    ws_.reset();
    http_.reset();
    std::lock_guard lock(mu_);
    state_ = core::RoomState::Stopped;
}

bool RoomConnection::is_running() const {
    std::lock_guard lock(mu_);
    return thread_.joinable() && state_ != core::RoomState::Stopped;
}

void RoomConnection::run() {
    while (!quit_) {
        {
            std::lock_guard lock(mu_);
            // A teleport's pose and flag go to the client together; any pose
            // set after it (still at the new spot) rides along with the flag.
            if (in_.teleport) {
                client_->teleport_to(in_.pose);
            } else if (in_.has_pose) {
                client_->set_local(in_.pose);
            }
            for (const auto& c : in_.chats) client_->chat(c);
            for (const uint16_t e : in_.emotes) client_->emote(e);
            for (const auto& l : in_.logic) client_->logic_input(l);
            if (in_.has_password) client_->set_password(in_.password);
            in_.has_pose = in_.teleport = in_.has_password = false;
            in_.chats.clear();
            in_.emotes.clear();
            in_.logic.clear();
        }
        const int64_t leave_at = leave_at_us_.load();
        if (leave_at > 0 && now_us() >= leave_at) {
            leave_at_us_ = 0;
            left_paused_ = true;
            client_->stop();  // the next step sends Leave and stops
        }
        client_->step(now_us());  // may block on the session request
        auto events = client_->take_events();
        auto snaps = client_->take_snapshots();
        const int64_t t = now_us();
        {
            std::lock_guard lock(mu_);
            for (auto& e : events) {
                if (events_.size() < 1024) events_.push_back(std::move(e));
            }
            for (auto& s : snaps) snaps_.push_back({std::move(s), t});
            if (snaps_.size() > 64) snaps_.erase(snaps_.begin(), snaps_.end() - 64);
            state_ = client_->state();
            your_id_ = client_->your_id();
            rtt_ms_ = client_->rtt_ms();
            clock_offset_us_ = client_->clock_offset_us();
            has_clock_ = client_->has_clock();
            tick_rate_ = client_->tick_rate();
            room_protocol_ = client_->room_protocol();
            stats_ = client_->stats();
            if (avatars_url_ != client_->avatars_url()) avatars_url_ = client_->avatars_url();
            if (token_ != client_->session_token()) token_ = client_->session_token();
            space_saves_ = client_->space_saves();
            avatar_share_ = client_->avatar_share();
            if (avatar_share_message_ != client_->avatar_share_message()) {
                avatar_share_message_ = client_->avatar_share_message();
            }
        }
        if (client_->state() == core::RoomState::Stopped) break;
        // 5 ms keeps socket latency low at a negligible CPU cost.
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
    }
    // stop(): one more step sends the close frame, so the room sees a clean
    // Leave now instead of a timeout 10 s later.
    if (client_->state() != core::RoomState::Stopped) client_->step(now_us());
}

void RoomConnection::set_local_pose(const godot::Vector3& position, const godot::Vector3& velocity,
                                    const godot::Quaternion& rotation, int64_t anim, int64_t flags) {
    core::Pose p;
    p.pos = {static_cast<float>(position.x), static_cast<float>(position.y), static_cast<float>(position.z)};
    p.vel = {static_cast<float>(velocity.x), static_cast<float>(velocity.y), static_cast<float>(velocity.z)};
    p.rot = {static_cast<float>(rotation.x), static_cast<float>(rotation.y), static_cast<float>(rotation.z),
             static_cast<float>(rotation.w)};
    p.anim = static_cast<uint8_t>(anim);
    p.flags = static_cast<uint8_t>(flags);
    std::lock_guard lock(mu_);
    in_.pose = p;
    in_.has_pose = true;
}

void RoomConnection::teleport_to(const godot::Vector3& position, const godot::Quaternion& rotation) {
    std::lock_guard lock(mu_);
    // Keeps the last anim and flags; a teleport stops all motion.
    in_.pose.pos = {static_cast<float>(position.x), static_cast<float>(position.y), static_cast<float>(position.z)};
    in_.pose.vel = {0, 0, 0};
    in_.pose.rot = {static_cast<float>(rotation.x), static_cast<float>(rotation.y), static_cast<float>(rotation.z),
                    static_cast<float>(rotation.w)};
    in_.has_pose = true;
    in_.teleport = true;
}

void RoomConnection::send_chat(const String& text) {
    std::string t = to_std(text.strip_edges());
    if (t.empty()) return;
    std::lock_guard lock(mu_);
    if (in_.chats.size() < 8) in_.chats.push_back(std::move(t));
}

void RoomConnection::send_emote(int64_t id) {
    std::lock_guard lock(mu_);
    if (in_.emotes.size() < 8) in_.emotes.push_back(static_cast<uint16_t>(id));
}

bool RoomConnection::send_logic_input(const String& kind, const String& target, const String& button,
                                      const String& value, int64_t index) {
    core::LogicInputData in;
    if (kind == "interact") {
        in.kind = core::LogicInputKind::Interact;
    } else if (kind == "pane_button") {
        in.kind = core::LogicInputKind::PaneButton;
    } else {
        return false;
    }
    in.target = to_std(target);
    in.button = to_std(button);
    in.value = to_std(value);
    in.index = index >= 0 && index <= 0xFFFF ? static_cast<int32_t>(index) : -1;
    if (in.target.empty() || in.target.size() > core::kMaxLogicName || in.button.size() > core::kMaxLogicName ||
        in.value.size() > contract::kMaxPaneValue) {
        return false;
    }
    std::lock_guard lock(mu_);
    if (room_protocol_ < core::RoomClient::kLogicProtocol || in_.logic.size() >= 16) return false;
    in_.logic.push_back(std::move(in));
    return true;
}

bool RoomConnection::send_build(const String& canvas, const godot::PackedByteArray& edits, int64_t seq) {
    core::LogicInputData in;
    in.kind = core::LogicInputKind::Build;
    in.target = to_std(canvas);
    in.edits.assign(edits.ptr(), edits.ptr() + edits.size());
    in.seq = static_cast<uint32_t>(std::clamp<int64_t>(seq, 0, UINT32_MAX));
    if (in.target.empty() || in.target.size() > core::kMaxLogicName || in.edits.empty() ||
        in.edits.size() % contract::kBuildEditBytes != 0 ||
        in.edits.size() > size_t(contract::kMaxBuildEdits) * contract::kBuildEditBytes) {
        return false;
    }
    std::lock_guard lock(mu_);
    if (room_protocol_ < core::RoomClient::kCanvasProtocol || in_.logic.size() >= 16) return false;
    in_.logic.push_back(std::move(in));
    return true;
}

bool RoomConnection::has_canvases() const {
    std::lock_guard lock(mu_);
    return room_protocol_ >= core::RoomClient::kCanvasProtocol;
}

bool RoomConnection::has_logic() const {
    std::lock_guard lock(mu_);
    return room_protocol_ >= core::RoomClient::kLogicProtocol;
}

void RoomConnection::submit_password(const String& password) {
    std::lock_guard lock(mu_);
    in_.password = to_std(password);
    in_.has_password = true;
}

Array RoomConnection::poll() {
    std::vector<core::RoomEvent> events;
    std::vector<Stamped> snaps;
    uint8_t rate = 20;
    {
        std::lock_guard lock(mu_);
        events.swap(events_);
        snaps.swap(snaps_);
        rate = tick_rate_;
    }
    presence_.set_tick_rate(rate);
    if (latency_us_ <= 0 && delayed_.empty()) {
        for (auto& s : snaps) presence_.push(std::move(s.snap), s.arrival_us);
    } else {
        for (auto& s : snaps) {
            s.arrival_us += latency_us_;
            delayed_.push_back(std::move(s));
        }
        const int64_t now = now_us();
        size_t due = 0;
        while (due < delayed_.size() && delayed_[due].arrival_us <= now) {
            presence_.push(std::move(delayed_[due].snap), delayed_[due].arrival_us);
            ++due;
        }
        delayed_.erase(delayed_.begin(), delayed_.begin() + static_cast<std::ptrdiff_t>(due));
    }
    Array out;
    for (const auto& e : events) {
        if (e.type == core::RoomEvent::Type::Welcome) presence_.reset();  // a new room: ticks start over
        out.push_back(event_dict(e));
    }
    return out;
}

Dictionary RoomConnection::get_stats() const {
    std::lock_guard lock(mu_);
    Dictionary d;
    d["bytes_in"] = static_cast<int64_t>(stats_.bytes_in);
    d["bytes_out"] = static_cast<int64_t>(stats_.bytes_out);
    d["frames_in"] = static_cast<int64_t>(stats_.frames_in);
    d["snapshots"] = static_cast<int64_t>(stats_.snapshots);
    d["late_snapshots"] = static_cast<int64_t>(stats_.late_snapshots);
    d["tick_rate"] = static_cast<int64_t>(tick_rate_);
    d["protocol"] = static_cast<int64_t>(core::RoomClient::protocol_version());
    return d;
}

void RoomConnection::pause(int64_t grace_ms) {
    if (!thread_.joinable()) return;
    leave_at_us_ = now_us() + std::max<int64_t>(grace_ms, 0) * 1000 + 1;
}

bool RoomConnection::resume() {
    leave_at_us_ = 0;
    return left_paused_.exchange(false);
}

void RoomConnection::set_simulated_latency_ms(int64_t ms) {
    latency_us_ = std::clamp<int64_t>(ms, 0, 2000) * 1000;
}

int64_t RoomConnection::get_simulated_latency_ms() const {
    return latency_us_ / 1000;
}

Array RoomConnection::sample() {
    presence_.sample(now_us(), scratch_);
    Array out;
    for (const auto& a : scratch_) {
        Dictionary d = pose_dict(a.pose);
        d["id"] = a.id;
        out.push_back(d);
    }
    return out;
}

String RoomConnection::get_state() const {
    std::lock_guard lock(mu_);
    return core::to_string(state_);
}

int64_t RoomConnection::get_your_id() const {
    std::lock_guard lock(mu_);
    return your_id_;
}

int64_t RoomConnection::get_server_time_ms() const {
    std::lock_guard lock(mu_);
    return has_clock_ ? (now_us() + clock_offset_us_) / 1000 : 0;
}

int64_t RoomConnection::get_rtt_ms() const {
    std::lock_guard lock(mu_);
    return rtt_ms_;
}

String RoomConnection::get_public_key() const {
    std::lock_guard lock(mu_);
    return to_godot(key_);
}

String RoomConnection::public_key_of(const godot::PackedByteArray& seed) {
    core::Identity::Seed s{};
    if (!seed_of(seed, s)) return {};
    return to_godot(core::Identity(s).public_key_text());
}

}  // namespace webspace
