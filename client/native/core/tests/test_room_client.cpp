#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <filesystem>
#include <fstream>

#include "fake_room.hpp"
#include "webspace/core/room_client.hpp"
#include "webspace/core/session.hpp"
#include "webspace/proto/quant.hpp"

using namespace webspace;
using namespace webspace::core;
using test::FakeSessionServer;
using test::FakeWs;
using test::Frames;
namespace wp = webspace::proto;
namespace quant = webspace::proto::quant;

namespace {
constexpr int64_t kMs = 1000;
const quant::Bounds kBox{{-256, -64, -256}, {256, 192, 256}};

Identity::Seed seed(uint8_t b) {
    Identity::Seed s{};
    s.fill(b);
    return s;
}

RoomOptions options() {
    return {"https://rooms.example/api/session", "/plaza", "Ada", "", "test"};
}

wp::AvatarState avatar(uint32_t id, std::array<double, 3> pos, std::array<double, 3> vel = {}) {
    const auto q = quant::quantize_pos(pos, kBox);
    return {id,
            wp::QPos(q[0], q[1], q[2]),
            wp::QVel(quant::quantize_vel(vel[0]), quant::quantize_vel(vel[1]), quant::quantize_vel(vel[2])),
            quant::quantize_rot({0, 0, 0, 1}),
            1,
            1};
}

bool has_event(const std::vector<RoomEvent>& ev, RoomEvent::Type t) {
    for (const auto& e : ev)
        if (e.type == t) return true;
    return false;
}

// Drives a client through session, socket and Welcome.
struct Rig {
    FakeSessionServer http;
    FakeWs ws;
    Frames frames;
    RoomClient client{http, ws, seed(7), options()};
    int64_t now = 1'000'000;

    void step(int64_t advance_ms = 0) {
        now += advance_ms * kMs;
        client.step(now);
    }
    void join(uint32_t id = 5, std::vector<wp::AvatarState> others = {}) {
        step();  // session + open
        step();  // socket open, Hello
        REQUIRE(client.state() == RoomState::Joining);
        ws.inbox.push_back(frames.welcome(id, std::move(others)));
        step();
        REQUIRE(client.state() == RoomState::Joined);
        client.take_snapshots();  // the Welcome's starting state
    }
};
}  // namespace

TEST_CASE("Session signs the challenge for host and space", "[room]") {
    FakeSessionServer http;
    const Identity id(seed(1));
    const auto r = request_session(http, "https://rooms.example/api/session", "/plaza", id, "");
    REQUIRE(r.status == SessionStatus::Ok);
    REQUIRE(r.token == "tok");
    REQUIRE(r.room_url == "wss://rooms.example/rt");
    REQUIRE(r.token_in_protocol);
    REQUIRE_FALSE(r.saves);
    REQUIRE(http.last_key == id.public_key_text());
    http.saves = true;
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "").saves);
    http.saves = false;

    http.required_password = "sesame";
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "").status ==
            SessionStatus::PasswordRequired);
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "nope").status ==
            SessionStatus::WrongPassword);
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "sesame").status ==
            SessionStatus::Ok);
    http.refuse = "too_many_tries";
    http.refuse_status = 429;
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "sesame").status ==
            SessionStatus::WrongPassword);
    http.refuse = "busy";
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "sesame").status ==
            SessionStatus::Network);
    http.refuse = "banned";
    http.refuse_status = 403;
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "sesame").status ==
            SessionStatus::Refused);
    http.down = true;
    REQUIRE(request_session(http, "https://rooms.example/api/session", "/plaza", id, "").status ==
            SessionStatus::Network);
    REQUIRE(request_session(http, "ftp://x/api/session", "/plaza", id, "").status == SessionStatus::Refused);
}

TEST_CASE("The room token goes in a subprotocol when the server takes it there", "[room]") {
    SessionResult s;
    s.token = "a.b-c_d";
    s.room_url = "wss://rooms.example/rt";
    s.token_in_protocol = true;
    const RoomSocket header = room_socket(s);
    REQUIRE(header.url == "wss://rooms.example/rt");
    REQUIRE(header.protocols == std::vector<std::string>{"webspace", "webspace.token.a.b-c_d"});

    s.token_in_protocol = false;  // wsd 0.1
    REQUIRE(room_socket(s).url == "wss://rooms.example/rt?token=a.b-c_d");
    REQUIRE(room_socket(s).protocols.empty());
    s.room_url = "wss://rooms.example/rt?x=1";
    REQUIRE(room_socket(s).url == "wss://rooms.example/rt?x=1&token=a.b-c_d");

    Rig old;
    old.http.header_token = false;
    old.step();
    REQUIRE(old.ws.url == "wss://rooms.example/rt?token=tok");
    REQUIRE(old.ws.protocols.empty());
}

TEST_CASE("RoomClient joins, sends Hello, Input and Ping", "[room]") {
    Rig r;
    REQUIRE(r.client.session_token().empty());
    r.step();
    REQUIRE(r.client.session_token() == "tok");  // for reports and moderation
    REQUIRE(r.ws.url == "wss://rooms.example/rt");
    REQUIRE(r.ws.protocols == std::vector<std::string>{"webspace", "webspace.token.tok"});
    r.step();
    const auto hellos = r.ws.sent_of(wp::Message::Hello);
    REQUIRE(hellos.size() == 1);
    REQUIRE(hellos[0]->message_as_Hello()->name()->str() == "Ada");
    r.ws.inbox.push_back(r.frames.welcome(5));
    r.step();
    REQUIRE(r.client.your_id() == 5);
    REQUIRE(has_event(r.client.take_events(), RoomEvent::Type::Welcome));

    Pose p;
    p.pos = {1, 0, 2};
    p.vel = {1.5f, 0, 0};
    r.client.set_local(p);
    for (int i = 0; i < 20; ++i) r.step(50);
    const auto inputs = r.ws.sent_of(wp::Message::Input);
    REQUIRE(inputs.size() >= 19);
    REQUIRE(inputs.size() <= 21);
    const auto* st = inputs.back()->message_as_Input()->state();
    const auto pos = quant::dequantize_pos({st->pos().x(), st->pos().y(), st->pos().z()}, kBox);
    REQUIRE(std::abs(pos[0] - 1) < 0.01);
    REQUIRE(st->vel().x() == 150);
    REQUIRE(r.ws.sent_of(wp::Message::Ping).size() >= 1);

    Pose far = p;
    far.pos = {30, 0, 2};
    r.client.teleport_to(far);
    r.step(50);
    const auto* jump = r.ws.sent_of(wp::Message::Input).back()->message_as_Input()->state();
    REQUIRE((jump->flags() & 2) != 0);
    const auto jumped = quant::dequantize_pos({jump->pos().x(), jump->pos().y(), jump->pos().z()}, kBox);
    REQUIRE(std::abs(jumped[0] - 30) < 0.01);  // the flag rides on the new pose, never the old one
    r.step(50);
    REQUIRE((r.ws.sent_of(wp::Message::Input).back()->message_as_Input()->state()->flags() & 2) == 0);
}

TEST_CASE("RoomClient holds poses back while the network is stuck", "[room]") {
    Rig r;
    r.join(5);
    Pose p;
    p.pos = {1, 0, 2};
    r.client.set_local(p);
    r.step(50);
    const size_t before = r.ws.sent_of(wp::Message::Input).size();
    r.ws.stuck = 60;
    p.pos = {5, 0, 2};
    r.client.teleport_to(p);
    for (int i = 0; i < 40; ++i) r.step(50);
    REQUIRE(r.ws.sent_of(wp::Message::Input).size() == before);
    // Moving again, it sends where the person is now, once.
    r.ws.stuck = 0;
    r.step(50);
    const auto inputs = r.ws.sent_of(wp::Message::Input);
    REQUIRE(inputs.size() == before + 1);
    const auto* st = inputs.back()->message_as_Input()->state();
    REQUIRE((st->flags() & 2) != 0);
    REQUIRE(std::abs(quant::dequantize_pos({st->pos().x(), st->pos().y(), st->pos().z()}, kBox)[0] - 5) < 0.01);
}

TEST_CASE("RoomClient keeps a teleport's flag until its pose is sent", "[room]") {
    Rig r;
    r.join(5);
    Pose p;
    p.pos = {1, 0, 2};
    r.client.set_local(p);
    r.step(50);
    const size_t before = r.ws.sent_of(wp::Message::Input).size();
    // Teleport between two input ticks, then a pose update at the new spot
    // before the next tick: one input goes out, flagged, at the new spot.
    Pose far = p;
    far.pos = {30, 0, 2};
    r.client.teleport_to(far);
    far.pos = {30.1f, 0, 2};
    r.client.set_local(far);
    r.step(50);
    const auto inputs = r.ws.sent_of(wp::Message::Input);
    REQUIRE(inputs.size() > before);
    const auto* st = inputs.back()->message_as_Input()->state();
    REQUIRE((st->flags() & 2) != 0);
    const auto pos = quant::dequantize_pos({st->pos().x(), st->pos().y(), st->pos().z()}, kBox);
    REQUIRE(std::abs(pos[0] - 30.1) < 0.01);
}

TEST_CASE("RoomClient applies delta snapshots and acks them", "[room]") {
    Rig r;
    r.join(5);
    r.ws.inbox.push_back(r.frames.snapshot(10, 0, {avatar(2, {1, 0, 1}), avatar(3, {5, 0, 5}, {2, 0, 0})}));
    r.step();
    auto snaps = r.client.take_snapshots();
    REQUIRE(snaps.size() == 1);
    REQUIRE(snaps[0].avatars.size() == 2);

    // Delta on tick 10: 2 moves, 3 is omitted (dead-reckoned), nothing new.
    r.ws.inbox.push_back(r.frames.snapshot(14, 10, {avatar(2, {2, 0, 1})}));
    r.step();
    snaps = r.client.take_snapshots();
    REQUIRE(snaps.size() == 1);
    REQUIRE(snaps[0].avatars.size() == 2);
    REQUIRE(std::abs(snaps[0].avatars[0].pose.pos[0] - 2) < 0.01);
    // 3 walked 4 ticks (0.2 s) at 2 m/s since tick 10.
    REQUIRE(std::abs(snaps[0].avatars[1].pose.pos[0] - 5.4) < 0.01);

    // The next Input acks tick 14.
    r.step(60);
    REQUIRE(r.ws.sent_of(wp::Message::Input).empty());  // no local state yet
    r.client.set_local({});
    r.step(60);
    REQUIRE(r.ws.sent_of(wp::Message::Input).back()->message_as_Input()->ack_tick() == 14);

    // Removal, and a delta against an unknown baseline is ignored.
    r.ws.inbox.push_back(r.frames.snapshot(15, 14, {}, {2}));
    r.ws.inbox.push_back(r.frames.snapshot(16, 3, {avatar(9, {0, 0, 0})}));
    r.step();
    snaps = r.client.take_snapshots();
    REQUIRE(snaps.size() == 1);
    REQUIRE(snaps[0].avatars.size() == 1);
    REQUIRE(snaps[0].avatars[0].id == 3);
}

TEST_CASE("RoomClient counts traffic and late snapshots", "[room]") {
    Rig r;
    r.join(5);
    const RoomStats before = r.client.stats();
    REQUIRE(RoomClient::protocol_version() >= 2);
    REQUIRE(before.bytes_out > 0);   // Hello
    REQUIRE(before.frames_in == 1);  // Welcome
    r.ws.inbox.push_back(r.frames.snapshot(10, 0, {avatar(2, {1, 0, 1})}));
    r.step();
    r.ws.inbox.push_back(r.frames.snapshot(11, 10, {avatar(2, {1, 0, 2})}));
    r.step(50);  // one tick at 20 Hz: on time
    r.ws.inbox.push_back(r.frames.snapshot(12, 11, {avatar(2, {1, 0, 3})}));
    r.step(150);  // three ticks: late
    const RoomStats& st = r.client.stats();
    REQUIRE(st.snapshots == 3);
    REQUIRE(st.late_snapshots == 1);
    REQUIRE(st.frames_in == 4);
    REQUIRE(st.bytes_in > before.bytes_in);
}

TEST_CASE("RoomClient reports corrections, chat and Pong timing", "[room]") {
    Rig r;
    r.join(5);
    r.ws.inbox.push_back(r.frames.snapshot(10, 0, {avatar(5, {3, 0, 3})}));
    r.ws.inbox.push_back(r.frames.chat(2, "hello"));
    r.step();
    const auto ev = r.client.take_events();
    bool correction = false, chat = false;
    for (const auto& e : ev) {
        if (e.type == RoomEvent::Type::Correction) correction = std::abs(e.pose.pos[0] - 3) < 0.01;
        if (e.type == RoomEvent::Type::Chat) chat = e.id == 2 && e.text == "hello";
    }
    REQUIRE(correction);
    REQUIRE(chat);
    REQUIRE(r.client.take_snapshots()[0].avatars.empty());  // own avatar is not a remote one

    r.client.chat("hi all");
    r.step();
    REQUIRE(r.ws.sent_of(wp::Message::Chat).back()->message_as_Chat()->text()->str() == "hi all");

    // The Welcome gave a first clock (its server_time_us is 1000).
    REQUIRE(r.client.has_clock());
    const uint64_t sent = static_cast<uint64_t>(r.now);
    r.now += 80 * kMs;
    r.ws.inbox.push_back(r.frames.pong(sent, sent + 5'000'000));
    r.step();
    REQUIRE(r.client.rtt_ms() == 80);
    REQUIRE(r.client.clock_offset_us() == 5'000'000 - 40'000);
}

TEST_CASE("RoomClient reconnects with backoff and stops when kicked for good", "[room]") {
    Rig r;
    r.join(5);
    r.ws.close();  // connection lost
    r.step();
    REQUIRE(r.client.state() == RoomState::Waiting);
    r.step(500);
    REQUIRE(r.client.state() == RoomState::Waiting);
    r.step(600);  // past the 1 s backoff: new session, new socket
    REQUIRE(r.http.challenges == 2);
    REQUIRE(r.ws.opens == 2);
    r.step();
    r.ws.inbox.push_back(r.frames.welcome(6));
    r.step();
    REQUIRE(r.client.state() == RoomState::Joined);

    r.ws.inbox.push_back(r.frames.kick(wp::KickReason::ServerShutdown));
    r.step();
    REQUIRE(r.client.state() == RoomState::Waiting);
    r.step(1100);
    r.step();
    r.ws.inbox.push_back(r.frames.welcome(7));
    r.step();
    REQUIRE(r.client.state() == RoomState::Joined);

    r.ws.inbox.push_back(r.frames.kick(wp::KickReason::Banned));
    r.step();
    REQUIRE(r.client.state() == RoomState::Stopped);
    r.step(60'000);
    REQUIRE(r.ws.opens == 3);

    REQUIRE(RoomClient::backoff_us(1) == 1'000'000);
    REQUIRE(RoomClient::backoff_us(3) == 4'000'000);
    REQUIRE(RoomClient::backoff_us(20) == 30'000'000);
}

TEST_CASE("RoomClient asks for a password and retries the network", "[room]") {
    Rig r;
    r.http.required_password = "sesame";
    r.step();
    REQUIRE(r.client.state() == RoomState::NeedsPassword);
    r.step(5000);
    REQUIRE(r.ws.opens == 0);
    r.client.set_password("sesame");
    r.step();
    REQUIRE(r.client.state() == RoomState::Connecting);

    Rig down;
    down.http.down = true;
    down.step();
    REQUIRE(down.client.state() == RoomState::Waiting);
    down.http.down = false;
    down.step(1100);
    REQUIRE(down.client.state() == RoomState::Connecting);

    Rig gone;
    gone.http.refuse = "not_allowed";
    gone.step();
    REQUIRE(gone.client.state() == RoomState::Stopped);
}

TEST_CASE("RoomClient times out a silent room and stop() leaves", "[room]") {
    Rig r;
    r.join(5);
    r.step(11'000);
    REQUIRE(r.client.state() == RoomState::Waiting);

    Rig s;
    s.join(5);
    s.client.stop();
    s.step();
    REQUIRE(s.client.state() == RoomState::Stopped);
    REQUIRE(s.ws.st == core::WsState::Closed);
}

TEST_CASE("RoomClient shares a custom avatar once per server", "[room][avatar]") {
    const auto dir = std::filesystem::temp_directory_path() / "webspace_room_avatar";
    std::filesystem::create_directories(dir);
    const auto file = dir / "me.glb";
    {
        std::ofstream out(file, std::ios::binary);
        out << "glTF-pretend-avatar";
    }
    const std::string sha(64, 'a');
    auto opts = [&] {
        RoomOptions o = options();
        o.avatar_url = "builtin:bo";
        o.avatar_file = file;
        o.avatar_sha256 = sha;
        return o;
    };
    auto hello_avatar = [](const FakeWs& ws) {
        return ws.sent_of(wp::Message::Hello).back()->message_as_Hello()->avatar_url()->str();
    };

    SECTION("a server that shares avatars gets the file, then only a HEAD") {
        FakeSessionServer http;
        http.avatars = "/api/avatars/";
        FakeWs ws;
        RoomClient c{http, ws, seed(7), opts()};
        c.step(1'000'000);
        c.step(1'000'000);
        REQUIRE(c.avatars_url() == "https://rooms.example/api/avatars/");
        REQUIRE(c.avatar_share() == AvatarShare::Shared);
        REQUIRE(http.puts == 1);
        REQUIRE(http.put_auth == "Bearer tok");
        REQUIRE(http.stored[sha] == "glTF-pretend-avatar");
        REQUIRE(hello_avatar(ws) == "sha256:" + sha);

        FakeWs ws2;
        RoomClient again{http, ws2, seed(7), opts()};
        again.step(1'000'000);
        again.step(1'000'000);
        REQUIRE(http.heads == 2);
        REQUIRE(http.puts == 1);
        REQUIRE(hello_avatar(ws2) == "sha256:" + sha);
    }
    SECTION("a server without shared avatars sees the built-in one") {
        FakeSessionServer http;
        FakeWs ws;
        RoomClient c{http, ws, seed(7), opts()};
        c.step(1'000'000);
        c.step(1'000'000);
        REQUIRE(c.avatar_share() == AvatarShare::Unsupported);
        REQUIRE(http.heads + http.puts == 0);
        REQUIRE(hello_avatar(ws) == "builtin:bo");
    }
    SECTION("a refused file falls back to the built-in avatar and says why") {
        FakeSessionServer http;
        http.avatars = "/api/avatars/";
        http.put_status = 422;
        FakeWs ws;
        RoomClient c{http, ws, seed(7), opts()};
        c.step(1'000'000);
        c.step(1'000'000);
        REQUIRE(c.avatar_share() == AvatarShare::Refused);
        REQUIRE(c.avatar_share_message() == "triangles is 40000, limit 32000");
        REQUIRE(hello_avatar(ws) == "builtin:bo");
    }
    SECTION("an avatars address on another origin is ignored (the token stays home)") {
        FakeSessionServer http;
        http.avatars = "https://elsewhere.example/api/avatars/";
        FakeWs ws;
        RoomClient c{http, ws, seed(7), opts()};
        c.step(1'000'000);
        c.step(1'000'000);
        REQUIRE(c.avatars_url().empty());
        REQUIRE(c.avatar_share() == AvatarShare::Unsupported);
        REQUIRE(hello_avatar(ws) == "builtin:bo");
    }
    std::filesystem::remove_all(dir);
}
