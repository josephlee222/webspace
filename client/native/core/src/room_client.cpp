#include "webspace/core/room_client.hpp"

#include <flatbuffers/flatbuffers.h>

#include <algorithm>
#include <cmath>
#include <fstream>

#include "webspace/core/canvas.hpp"
#include "webspace/core/session.hpp"
#include "webspace/proto/contract_generated.h"
#include "webspace/proto/quant.hpp"
#include "webspace/proto/webspace_generated.h"

namespace webspace::core {

namespace wp = webspace::proto;
namespace quant = webspace::proto::quant;

namespace {
constexpr int64_t kSecond = 1'000'000;
constexpr int64_t kConnectTimeout = 10 * kSecond;  // socket open and Welcome
constexpr int64_t kSilenceTimeout = 10 * kSecond;  // no frame at all: reconnect
constexpr size_t kViewRing = 32;                   // matches wsd's room/interest.go
constexpr size_t kMaxEvents = 512;
constexpr size_t kMaxSnapshots = 64;

struct Entry {
    wp::AvatarState st;
    uint32_t since = 0;  // tick the state arrived in
};

struct View {
    uint32_t tick = 0;
    bool valid = false;
    std::vector<Entry> ents;  // sorted by id
};

Pose to_pose(const wp::AvatarState& s, const quant::Bounds& b) {
    Pose p;
    const auto pos = quant::dequantize_pos({s.pos().x(), s.pos().y(), s.pos().z()}, b);
    const auto rot = quant::dequantize_rot(s.rot());
    for (int a = 0; a < 3; ++a) p.pos[a] = static_cast<float>(pos[a]);
    p.vel = {static_cast<float>(quant::dequantize_vel(s.vel().x())),
             static_cast<float>(quant::dequantize_vel(s.vel().y())),
             static_cast<float>(quant::dequantize_vel(s.vel().z()))};
    for (int a = 0; a < 4; ++a) p.rot[a] = static_cast<float>(rot[a]);
    p.anim = s.anim();
    p.flags = s.flags();
    return p;
}

bool retryable_kick(wp::KickReason r) {
    switch (r) {
        case wp::KickReason::ServerShutdown:
        case wp::KickReason::Timeout:
        case wp::KickReason::RoomClosed:
        case wp::KickReason::SpaceUpdated:  // protocol 5: join again (reloads the space first)
        case wp::KickReason::Unknown:
            return true;
        default:  // Kicked, Banned, ProtocolMismatch, RateLimited, Replaced
            return false;
    }
}
}  // namespace

const char* to_string(RoomState s) {
    switch (s) {
        case RoomState::Idle:
            return "idle";
        case RoomState::Authenticating:
            return "authenticating";
        case RoomState::Connecting:
            return "connecting";
        case RoomState::Joining:
            return "joining";
        case RoomState::Joined:
            return "joined";
        case RoomState::Waiting:
            return "waiting";
        case RoomState::NeedsPassword:
            return "needs_password";
        case RoomState::Stopped:
            return "stopped";
    }
    return "unknown";
}

const char* to_string(AvatarShare s) {
    switch (s) {
        case AvatarShare::None:
            return "none";
        case AvatarShare::Unsupported:
            return "unsupported";
        case AvatarShare::Shared:
            return "shared";
        case AvatarShare::Refused:
            return "refused";
        case AvatarShare::Failed:
            return "failed";
    }
    return "unknown";
}

namespace {
// Keeps the status and a short body (an error answer's JSON).
class ShortSink : public HttpSink {
public:
    int status = 0;
    std::string body;
    bool on_head(const HttpResponseHead& head) override {
        status = head.status;
        return true;
    }
    bool on_body(std::span<const uint8_t> data) override {
        if (body.size() < 4096) body.append(reinterpret_cast<const char*>(data.data()), data.size());
        return true;
    }
};

bool is_sha256_hex(const std::string& s) {
    return s.size() == 64 &&
           std::all_of(s.begin(), s.end(), [](char c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'); });
}

// The "message" of a {"error", "message"} answer, else the status.
std::string answer_message(const ShortSink& sink) {
    const auto at = sink.body.find("\"message\":\"");
    if (at != std::string::npos) {
        const auto start = at + 11;
        const auto end = sink.body.find('"', start);
        if (end != std::string::npos) return sink.body.substr(start, end - start);
    }
    return "HTTP " + std::to_string(sink.status);
}
}  // namespace

struct RoomClient::Impl {
    flatbuffers::FlatBufferBuilder fb{512};
    quant::Bounds bounds;
    std::array<View, kViewRing> ring;
    uint32_t ack = 0;
    RoomSocket room;  // where the socket opens, and the token's subprotocol
    std::string token;
    std::vector<uint8_t> frame;
    std::vector<Entry> scratch;
};

RoomClient::RoomClient(HttpTransport& http, WsTransport& ws, const Identity::Seed& seed, RoomOptions options)
    : http_(http),
      ws_(ws),
      identity_(seed),
      key_text_(identity_.public_key_text()),
      opt_(std::move(options)),
      impl_(std::make_unique<Impl>()) {}

RoomClient::~RoomClient() {
    ws_.close();
}

int64_t RoomClient::backoff_us(int failures) {
    const int n = std::clamp(failures - 1, 0, 5);
    return std::min<int64_t>(int64_t{1} << n, 30) * kSecond;
}

void RoomClient::set_state(RoomState s, const std::string& message) {
    if (s == state_ && message.empty()) return;
    state_ = s;
    RoomEvent e;
    e.type = RoomEvent::Type::State;
    e.state = s;
    e.text = message;
    if (events_.size() < kMaxEvents) events_.push_back(std::move(e));
}

void RoomClient::set_local(const Pose& pose) {
    local_ = pose;
    has_local_ = true;
}

void RoomClient::teleport_to(const Pose& pose) {
    local_ = pose;
    has_local_ = true;
    teleport_ = true;
}

void RoomClient::chat(const std::string& text) {
    if (!text.empty() && outbox_chat_.size() < 8) outbox_chat_.push_back(text);
}

void RoomClient::emote(uint16_t id) {
    if (outbox_emote_.size() < 8) outbox_emote_.push_back(id);
}

void RoomClient::set_password(const std::string& password) {
    password_ = password;
    if (state_ == RoomState::NeedsPassword) state_ = RoomState::Idle;
}

void RoomClient::stop() {
    stop_ = true;
}

std::vector<RoomEvent> RoomClient::take_events() {
    return std::exchange(events_, {});
}

std::vector<ResolvedSnapshot> RoomClient::take_snapshots() {
    return std::exchange(snapshots_, {});
}

void RoomClient::drop_connection(const std::string& why, bool retry, int64_t now_us) {
    ws_.close();
    your_id_ = 0;
    room_protocol_ = 0;
    outbox_logic_.clear();  // presses were for that session's state
    impl_->ack = 0;
    for (auto& v : impl_->ring) v.valid = false;
    if (!retry) {
        set_state(RoomState::Stopped, why);
        return;
    }
    ++failures_;
    wait_until_us_ = now_us + backoff_us(failures_);
    set_state(RoomState::Waiting, why);
}

void RoomClient::authenticate() {
    set_state(RoomState::Authenticating);
    const SessionResult r = request_session(http_, opt_.session_url, opt_.space_path, identity_, password_, &stop_);
    switch (r.status) {
        case SessionStatus::Ok:
            impl_->room = room_socket(r);
            impl_->token = r.token;
            avatars_url_ = r.avatars_url;
            space_saves_ = r.saves;
            share_avatar();
            return;
        case SessionStatus::PasswordRequired:
        case SessionStatus::WrongPassword:
            password_.clear();
            set_state(RoomState::NeedsPassword, r.message);
            return;
        case SessionStatus::Refused:
            set_state(RoomState::Stopped, r.message);
            return;
        case SessionStatus::Network:
        case SessionStatus::BadAnswer:
            impl_->room = {};
            set_state(RoomState::Idle, r.message);  // the caller turns this into a backoff
            return;
    }
}

// Runs after each session, before the socket opens: a HEAD tells whether
// the server already has the file (from an earlier join, or anyone else
// with the same avatar); only then is it uploaded. Whatever happens, the
// join goes on, with the built-in avatar if sharing did not work.
const std::string& RoomClient::session_token() const {
    return impl_->token;
}

void RoomClient::share_avatar() {
    hello_avatar_ = opt_.avatar_url;
    avatar_share_message_.clear();
    if (opt_.avatar_sha256.empty() || !is_sha256_hex(opt_.avatar_sha256)) {
        avatar_share_ = AvatarShare::None;
        return;
    }
    if (avatars_url_.empty()) {
        avatar_share_ = AvatarShare::Unsupported;
        return;
    }
    const std::string url = avatars_url_ + opt_.avatar_sha256;
    auto fail = [&](AvatarShare how, std::string why) {
        avatar_share_ = how;
        avatar_share_message_ = std::move(why);
    };
    HttpRequest head;
    head.url = url;
    head.method = "HEAD";
    head.cancel = &stop_;
    ShortSink seen;
    HttpResult r = http_.fetch(head, seen);
    if (r.outcome != HttpOutcome::Complete) return fail(AvatarShare::Failed, r.message);
    if (seen.status != 200) {
        if (seen.status != 404) return fail(AvatarShare::Failed, "HTTP " + std::to_string(seen.status));
        std::error_code ec;
        const auto size = std::filesystem::file_size(opt_.avatar_file, ec);
        if (ec) return fail(AvatarShare::Failed, "cannot read the avatar file");
        if (size > contract::kMaxAvatarBytes) return fail(AvatarShare::Refused, "the avatar file is larger than 8 MB");
        HttpRequest put;
        put.url = url;
        put.method = "PUT";
        put.cancel = &stop_;
        put.headers = {{"Authorization", "Bearer " + impl_->token}, {"Content-Type", "model/gltf-binary"}};
        put.body.resize(size_t(size));
        std::ifstream in(opt_.avatar_file, std::ios::binary);
        if (!in.read(put.body.data(), std::streamsize(size)))
            return fail(AvatarShare::Failed, "cannot read the avatar file");
        ShortSink stored;
        r = http_.fetch(put, stored);
        if (r.outcome != HttpOutcome::Complete) return fail(AvatarShare::Failed, r.message);
        if (stored.status != 200 && stored.status != 201) {
            const bool refused =
                stored.status >= 400 && stored.status < 500 && stored.status != 429 && stored.status != 401;
            return fail(refused ? AvatarShare::Refused : AvatarShare::Failed, answer_message(stored));
        }
    }
    avatar_share_ = AvatarShare::Shared;
    hello_avatar_ = "sha256:" + opt_.avatar_sha256;
}

void RoomClient::step(int64_t now_us) {
    if (stop_ && state_ != RoomState::Stopped) {
        ws_.close();
        set_state(RoomState::Stopped, "left the room");
        return;
    }
    switch (state_) {
        case RoomState::Stopped:
        case RoomState::NeedsPassword:
            return;
        case RoomState::Waiting:
            if (now_us < wait_until_us_) return;
            [[fallthrough]];
        case RoomState::Idle: {
            authenticate();
            if (state_ != RoomState::Authenticating) {
                if (state_ == RoomState::Idle) {  // network trouble: back off
                    ++failures_;
                    wait_until_us_ = now_us + backoff_us(failures_);
                    state_ = RoomState::Waiting;
                }
                return;
            }
            if (!ws_.open(impl_->room.url, impl_->room.protocols)) {
                drop_connection("cannot open the room socket", true, now_us);
                return;
            }
            phase_start_us_ = now_us;
            set_state(RoomState::Connecting);
            return;
        }
        case RoomState::Authenticating:
            return;  // not reached: authenticate() is synchronous
        case RoomState::Connecting: {
            ws_.poll();
            const WsState ws = ws_.state();
            if (ws == WsState::Open) {
                auto& fb = impl_->fb;
                fb.Clear();
                // The envelope says v2, which every server takes; the Hello
                // says what this client speaks (docs/realtime.md).
                const auto hello =
                    wp::CreateHelloDirect(fb, opt_.name.c_str(), hello_avatar_.c_str(), opt_.client_version.c_str(),
                                          static_cast<uint16_t>(wp::ProtocolVersion::Current));
                wp::FinishEnvelopeBuffer(
                    fb, wp::CreateEnvelope(fb, wp::ProtocolVersion::V2, wp::Message::Hello, hello.Union()));
                send_frame(fb.GetBufferPointer(), fb.GetSize());
                last_rx_us_ = now_us;
                set_state(RoomState::Joining);
            } else if (ws == WsState::Closed || now_us - phase_start_us_ > kConnectTimeout) {
                drop_connection("cannot connect to the room", true, now_us);
            }
            return;
        }
        case RoomState::Joining:
        case RoomState::Joined:
            break;
    }

    ws_.poll();
    while (ws_.receive(impl_->frame)) {
        last_rx_us_ = now_us;
        handle_frame(impl_->frame, now_us);
        if (state_ != RoomState::Joining && state_ != RoomState::Joined) return;
    }
    if (ws_.state() == WsState::Closed) {
        drop_connection("connection lost", true, now_us);
        return;
    }
    if (state_ == RoomState::Joining) {
        if (now_us - phase_start_us_ > kConnectTimeout) drop_connection("no answer from the room", true, now_us);
        return;
    }
    if (now_us - last_rx_us_ > kSilenceTimeout) {
        drop_connection("the room stopped answering", true, now_us);
        return;
    }
    auto& fb = impl_->fb;
    for (const auto& text : outbox_chat_) {
        fb.Clear();
        const auto c = wp::CreateChatDirect(fb, 0, text.c_str());
        wp::FinishEnvelopeBuffer(fb,
                                 wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, wp::Message::Chat, c.Union()));
        send_frame(fb.GetBufferPointer(), fb.GetSize());
    }
    outbox_chat_.clear();
    for (const uint16_t id : outbox_emote_) {
        fb.Clear();
        const auto e = wp::CreateEmote(fb, 0, id);
        wp::FinishEnvelopeBuffer(fb,
                                 wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, wp::Message::Emote, e.Union()));
        send_frame(fb.GetBufferPointer(), fb.GetSize());
    }
    outbox_emote_.clear();
    for (const auto& in : outbox_logic_) {
        fb.Clear();
        const auto l = wp::CreateLogicInputDirect(fb, static_cast<wp::LogicInputKind>(in.kind), in.target.c_str(),
                                                  in.button.c_str(), in.value.c_str(), in.index < 0 ? -1 : in.index,
                                                  in.edits.empty() ? nullptr : &in.edits, in.seq);
        wp::FinishEnvelopeBuffer(
            fb, wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, wp::Message::LogicInput, l.Union()));
        send_frame(fb.GetBufferPointer(), fb.GetSize());
    }
    outbox_logic_.clear();
    // On a stalled network poses would only queue up: the newest goes when it moves again.
    if (now_us >= next_input_us_ && ws_.unsent() == 0) send_input(now_us);
    if (now_us >= next_ping_us_) send_ping(now_us);
}

bool RoomClient::logic_input(const LogicInputData& in) {
    if (room_protocol_ < kLogicProtocol || outbox_logic_.size() >= 16) return false;
    if (in.target.empty() || in.target.size() > kMaxLogicName || in.button.size() > kMaxLogicName ||
        in.value.size() > contract::kMaxPaneValue) {
        return false;
    }
    if (in.kind == LogicInputKind::Build &&
        (room_protocol_ < kCanvasProtocol || in.edits.empty() || in.edits.size() % contract::kBuildEditBytes != 0 ||
         in.edits.size() > size_t(contract::kMaxBuildEdits) * contract::kBuildEditBytes)) {
        return false;
    }
    outbox_logic_.push_back(in);
    return true;
}

void RoomClient::send_input(int64_t now_us) {
    const int64_t period = kSecond / std::max<int>(tick_rate_, 1);
    next_input_us_ = std::max(next_input_us_ + period, now_us);
    if (!has_local_) return;
    std::array<double, 3> pos{local_.pos[0], local_.pos[1], local_.pos[2]};
    const auto q = quant::quantize_pos(pos, impl_->bounds);
    const wp::AvatarState st(0, wp::QPos(q[0], q[1], q[2]),
                             wp::QVel(quant::quantize_vel(local_.vel[0]), quant::quantize_vel(local_.vel[1]),
                                      quant::quantize_vel(local_.vel[2])),
                             quant::quantize_rot({local_.rot[0], local_.rot[1], local_.rot[2], local_.rot[3]}),
                             local_.anim, static_cast<uint8_t>(local_.flags | (teleport_ ? 2 : 0)));
    teleport_ = false;
    auto& fb = impl_->fb;
    fb.Clear();
    const auto in = wp::CreateInput(fb, ++seq_, impl_->ack, &st);
    wp::FinishEnvelopeBuffer(fb, wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, wp::Message::Input, in.Union()));
    send_frame(fb.GetBufferPointer(), fb.GetSize());
}

void RoomClient::send_ping(int64_t now_us) {
    next_ping_us_ = now_us + kSecond;
    auto& fb = impl_->fb;
    fb.Clear();
    const auto p = wp::CreatePing(fb, static_cast<uint64_t>(now_us));
    wp::FinishEnvelopeBuffer(fb, wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, wp::Message::Ping, p.Union()));
    send_frame(fb.GetBufferPointer(), fb.GetSize());
}

void RoomClient::send_frame(const uint8_t* data, size_t size) {
    if (ws_.send({data, size})) stats_.bytes_out += size;
}

void RoomClient::count_snapshot(int64_t now_us) {
    ++stats_.snapshots;
    const int64_t tick_us = kSecond / std::max<int>(tick_rate_, 1);
    if (last_snapshot_us_ >= 0 && now_us - last_snapshot_us_ > 2 * tick_us) ++stats_.late_snapshots;
    last_snapshot_us_ = now_us;
}

void RoomClient::handle_frame(const std::vector<uint8_t>& frame, int64_t now_us) {
    ++stats_.frames_in;
    stats_.bytes_in += frame.size();
    flatbuffers::Verifier verifier(frame.data(), frame.size());
    if (!wp::EnvelopeBufferHasIdentifier(frame.data()) || !wp::VerifyEnvelopeBuffer(verifier)) return;
    const wp::Envelope* env = wp::GetEnvelope(frame.data());
    auto push = [this](RoomEvent e) {
        if (events_.size() < kMaxEvents) events_.push_back(std::move(e));
    };
    auto user_of = [](const wp::UserInfo* u) {
        RoomUser r;
        if (!u) return r;
        r.id = u->id();
        if (u->name()) r.name = u->name()->str();
        if (u->avatar_url()) r.avatar_url = u->avatar_url()->str();
        if (u->key()) r.key = u->key()->str();
        return r;
    };
    auto& m = *impl_;
    switch (env->message_type()) {
        case wp::Message::Welcome: {
            const auto* w = env->message_as_Welcome();
            your_id_ = w->your_id();
            tick_rate_ = std::max<uint8_t>(w->tick_rate(), 1);
            if (const auto* b = w->bounds()) {
                m.bounds.min = {b->min().x(), b->min().y(), b->min().z()};
                m.bounds.max = {b->max().x(), b->max().y(), b->max().z()};
            }
            RoomEvent e;
            e.type = RoomEvent::Type::Welcome;
            e.id = your_id_;
            e.instance = w->instance();
            e.tick_rate = tick_rate_;
            // v0.1 servers leave the field out: they speak v2.
            room_protocol_ = w->protocol() != 0 ? w->protocol() : 2;
            e.protocol = room_protocol_;
            if (w->users()) {
                for (const auto* u : *w->users()) e.users.push_back(user_of(u));
            }
            push(std::move(e));
            // The Welcome's snapshot is the starting state; deltas begin once
            // a regular snapshot is acked.
            if (const auto* s = w->snapshot(); s && s->avatars()) {
                ResolvedSnapshot rs;
                rs.tick = s->tick();
                for (const auto* a : *s->avatars()) rs.avatars.push_back({a->id(), to_pose(*a, m.bounds)});
                std::sort(rs.avatars.begin(), rs.avatars.end(),
                          [](const RemoteAvatar& x, const RemoteAvatar& y) { return x.id < y.id; });
                snapshots_.push_back(std::move(rs));
            }
            // A first clock from the Welcome (off by up to half a round
            // trip) until a Pong gives a better one.
            if (rtt_us_ < 0 && w->server_time_us() != 0) {
                offset_us_ = static_cast<int64_t>(w->server_time_us()) - now_us;
                has_clock_ = true;
            }
            failures_ = 0;
            next_input_us_ = now_us;
            next_ping_us_ = now_us;
            set_state(RoomState::Joined);
            last_snapshot_us_ = -1;  // a gap across a reconnect is not lateness
            break;
        }
        case wp::Message::Snapshot: {
            if (state_ != RoomState::Joined) break;
            const auto* s = env->message_as_Snapshot();
            const uint32_t tick = s->tick();
            const View* base = nullptr;
            if (s->baseline() != 0) {
                const View& v = m.ring[s->baseline() % kViewRing];
                if (!v.valid || v.tick != s->baseline()) break;  // cannot apply: keep acking the old tick
                base = &v;
            }
            // Next view = base - removed + avatars (both sorted by id).
            m.scratch.clear();
            if (base) m.scratch = base->ents;
            if (const auto* rm = s->removed()) {
                for (const uint32_t id : *rm) {
                    std::erase_if(m.scratch, [id](const Entry& e) { return e.st.id() == id; });
                }
            }
            if (const auto* av = s->avatars()) {
                for (const auto* a : *av) {
                    if (a->id() == your_id_) {
                        RoomEvent e;
                        e.type = RoomEvent::Type::Correction;
                        e.pose = to_pose(*a, m.bounds);
                        push(std::move(e));
                        continue;
                    }
                    auto it = std::lower_bound(m.scratch.begin(), m.scratch.end(), a->id(),
                                               [](const Entry& e, uint32_t id) { return e.st.id() < id; });
                    if (it != m.scratch.end() && it->st.id() == a->id()) {
                        *it = {*a, tick};
                    } else {
                        m.scratch.insert(it, Entry{*a, tick});
                    }
                }
            }
            View& next = m.ring[tick % kViewRing];
            next.tick = tick;
            next.valid = true;
            next.ents.swap(m.scratch);
            if (tick > m.ack) m.ack = tick;

            ResolvedSnapshot rs;
            rs.tick = tick;
            rs.avatars.reserve(next.ents.size());
            const double rate = tick_rate_;
            for (const Entry& e : next.ents) {
                Pose p = to_pose(e.st, m.bounds);
                const double dt = static_cast<double>(tick - e.since) / rate;
                for (int a = 0; a < 3; ++a) p.pos[a] += static_cast<float>(p.vel[a] * dt);
                rs.avatars.push_back({e.st.id(), p});
            }
            if (snapshots_.size() >= kMaxSnapshots) snapshots_.erase(snapshots_.begin());
            snapshots_.push_back(std::move(rs));
            count_snapshot(now_us);
            break;
        }
        case wp::Message::LogicState: {
            if (state_ != RoomState::Joined) break;
            RoomEvent e;
            e.type = RoomEvent::Type::Logic;
            e.logic = decode_logic_state(frame);
            if (e.logic) push(std::move(e));
            break;
        }
        case wp::Message::LogicEffect: {
            if (state_ != RoomState::Joined) break;
            RoomEvent e;
            e.type = RoomEvent::Type::LogicEffect;
            if (decode_logic_effect(frame, e.effect)) push(std::move(e));
            break;
        }
        case wp::Message::LogicCanvasEdits: {
            if (state_ != RoomState::Joined) break;
            RoomEvent e;
            e.type = RoomEvent::Type::CanvasEdits;
            if (decode_logic_canvas_edits(frame, e.canvas_batches) && !e.canvas_batches.empty()) push(std::move(e));
            break;
        }
        case wp::Message::Join: {
            RoomEvent e;
            e.type = RoomEvent::Type::Join;
            e.users.push_back(user_of(env->message_as_Join()->user()));
            e.id = e.users.back().id;
            push(std::move(e));
            break;
        }
        case wp::Message::Leave: {
            RoomEvent e;
            e.type = RoomEvent::Type::Leave;
            e.id = env->message_as_Leave()->id();
            push(std::move(e));
            break;
        }
        case wp::Message::Chat: {
            const auto* c = env->message_as_Chat();
            RoomEvent e;
            e.type = RoomEvent::Type::Chat;
            e.id = c->from();
            if (c->text()) e.text = c->text()->str();
            push(std::move(e));
            break;
        }
        case wp::Message::Emote: {
            const auto* c = env->message_as_Emote();
            RoomEvent e;
            e.type = RoomEvent::Type::Emote;
            e.id = c->from();
            e.code = c->emote();
            push(std::move(e));
            break;
        }
        case wp::Message::Error: {
            const auto* c = env->message_as_Error();
            RoomEvent e;
            e.type = RoomEvent::Type::Error;
            e.code = static_cast<int>(c->code());
            if (c->message()) e.text = c->message()->str();
            push(std::move(e));
            break;
        }
        case wp::Message::Kick: {
            const auto* k = env->message_as_Kick();
            RoomEvent e;
            e.type = RoomEvent::Type::Kicked;
            e.code = static_cast<int>(k->reason());
            e.text = k->message() ? k->message()->str() : std::string(wp::EnumNameKickReason(k->reason()));
            push(e);
            drop_connection(e.text, retryable_kick(k->reason()), now_us);
            break;
        }
        case wp::Message::Pong: {
            const auto* p = env->message_as_Pong();
            const int64_t sent = static_cast<int64_t>(p->client_time_us());
            const int64_t rtt = now_us - sent;
            if (rtt < 0 || rtt > 30 * kSecond) break;
            // Keep the offset from the fastest round trip: it has the least
            // queueing in it. Let it age so a route change is picked up.
            if (rtt_us_ < 0 || rtt <= rtt_us_ * 5 / 4) {
                offset_us_ = static_cast<int64_t>(p->server_time_us()) - (sent + rtt / 2);
                has_clock_ = true;
            }
            rtt_us_ = rtt_us_ < 0 ? rtt : (rtt_us_ * 7 + rtt) / 8;
            break;
        }
        default:
            break;
    }
}

int RoomClient::protocol_version() {
    return static_cast<int>(wp::ProtocolVersion::Current);
}

}  // namespace webspace::core
