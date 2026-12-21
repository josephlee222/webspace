#include <catch2/catch_test_macros.hpp>

#include <string>

#include "fake_room.hpp"
#include "webspace/core/canvas.hpp"
#include "webspace/core/logic.hpp"
#include "webspace/core/room_client.hpp"
#include "webspace/proto/contract_generated.h"

using namespace webspace;
using namespace webspace::core;
using test::FakeSessionServer;
using test::FakeWs;
using test::Frames;
namespace wp = webspace::proto;

namespace {
Identity::Seed seed() {
    Identity::Seed s{};
    s.fill(3);
    return s;
}

struct LogicRig {
    FakeSessionServer http;
    FakeWs ws;
    Frames frames;
    RoomClient client{http, ws, seed(), {"https://rooms.example/api/session", "/plaza", "Ada", "", "test"}};
    int64_t now = 1'000'000;

    void step(int64_t ms = 0) {
        now += ms * 1000;
        client.step(now);
    }
    void join(std::vector<uint8_t> welcome) {
        step();
        step();
        ws.inbox.push_back(std::move(welcome));
        step();
        REQUIRE(client.state() == RoomState::Joined);
    }
};

const RoomEvent* find(const std::vector<RoomEvent>& ev, RoomEvent::Type t) {
    for (const auto& e : ev)
        if (e.type == t) return &e;
    return nullptr;
}
}  // namespace

TEST_CASE("JsonValue parses values and refuses deep or broken JSON", "[logic]") {
    const auto v = JsonValue::parse(R"({"q":"Pick b","n":3.5,"ok":true,"list":[1,null,"x"]})");
    REQUIRE(v.kind == JsonValue::Kind::Map);
    REQUIRE(v.keys.size() == 4);
    REQUIRE(v.items.size() == 4);
    REQUIRE(v.keys[0] == "q");
    REQUIRE(v.items[0].text == "Pick b");
    REQUIRE(v.items[1].number == 3.5);
    REQUIRE(v.items[2].boolean);
    REQUIRE(v.items[3].items.size() == 3);
    REQUIRE(v.items[3].items[1].kind == JsonValue::Kind::Null);

    REQUIRE(JsonValue::parse("{broken").kind == JsonValue::Kind::Null);
    REQUIRE(JsonValue::parse(std::string(40, '[') + std::string(40, ']')).kind == JsonValue::Kind::Null);
    // Brackets inside strings are not nesting.
    REQUIRE(JsonValue::parse("\"" + std::string(40, '[') + "\"").kind == JsonValue::Kind::Text);
}

TEST_CASE("RoomClient says v3 in a v2 envelope and decodes logic", "[room][logic]") {
    LogicRig r;
    r.step();
    r.step();
    const auto hellos = r.ws.sent_of(wp::Message::Hello);
    REQUIRE(hellos.size() == 1);
    REQUIRE(hellos[0]->version() == wp::ProtocolVersion::V2);
    REQUIRE(hellos[0]->message_as_Hello()->protocol() == static_cast<uint16_t>(wp::ProtocolVersion::Current));
    r.ws.inbox.push_back(r.frames.welcome(5));
    r.ws.inbox.push_back(r.frames.logic_state(true, "presses", "4"));
    r.ws.inbox.push_back(r.frames.logic_effect(wp::LogicEffectKind::Toast, "Ada pressed"));
    r.step();
    REQUIRE(r.client.room_protocol() == 3);
    const auto ev = r.client.take_events();
    REQUIRE(find(ev, RoomEvent::Type::Welcome)->protocol == 3);
    const RoomEvent* le = find(ev, RoomEvent::Type::Logic);
    REQUIRE(le);
    const LogicUpdate& u = *le->logic;
    REQUIRE(u.full);
    REQUIRE(u.vars.size() == 1);
    REQUIRE(u.vars[0].name == "presses");
    REQUIRE(u.vars[0].value.number == 4);
    REQUIRE(u.gone == std::vector<uint32_t>{9});
    REQUIRE(u.machines[0].state == "asking");
    REQUIRE(u.panes[0].personal);
    REQUIRE(u.panes[0].data[0].value.items.size() == 2);
    REQUIRE(u.things[0].has_pos);
    REQUIRE(u.things[0].pos[2] == 3);
    REQUIRE(u.things[0].move_start_us == 5000);
    REQUIRE(u.things[0].anim == "open");
    REQUIRE(u.lights[0].color == "#ffcc00");
    REQUIRE(u.lights[0].energy < 0);
    REQUIRE(u.portals.size() == 1);  // protocol 4
    REQUIRE(u.portals[0].name == "gallery_gate");
    REQUIRE_FALSE(u.portals[0].active);
    REQUIRE(u.npcs.size() == 1);
    REQUIRE(u.npcs[0].name == "pip");
    REQUIRE(u.npcs[0].avatar == "builtin:explorer");
    REQUIRE(u.npcs[0].yaw == 90.0f);
    REQUIRE(u.npcs[0].route.size() == 2);
    REQUIRE(u.npcs[0].route[1][0] == 4.0f);
    REQUIRE(u.npcs[0].route_start_us == 7000);
    REQUIRE(u.sets.size() == 1);
    REQUIRE(u.sets[0].name == "plots");
    REQUIRE_FALSE(u.sets[0].full);
    REQUIRE(u.sets[0].items.size() == 2);
    REQUIRE(u.sets[0].items[0].index == 4);
    REQUIRE(u.sets[0].items[0].model == "soil");
    REQUIRE(u.sets[0].items[0].label == "ada's plot");
    REQUIRE(u.sets[0].items[1].index == 7);
    REQUIRE(u.sets[0].items[1].model.empty());
    REQUIRE(u.npcs[0].say == "Hi!");
    const RoomEvent* ef = find(ev, RoomEvent::Type::LogicEffect);
    REQUIRE(ef);
    REQUIRE(ef->effect.kind == LogicEffectKind::Toast);
    REQUIRE(ef->effect.text == "Ada pressed");

    REQUIRE(r.client.logic_input({LogicInputKind::PaneButton, "answers", "choice", "b"}));
    REQUIRE_FALSE(r.client.logic_input({LogicInputKind::Interact, "", "", ""}));
    REQUIRE_FALSE(r.client.logic_input({LogicInputKind::Interact, std::string(65, 'x'), "", ""}));
    r.step(10);
    const auto sent = r.ws.sent_of(wp::Message::LogicInput);
    REQUIRE(sent.size() == 1);
    const auto* in = sent[0]->message_as_LogicInput();
    REQUIRE(in->kind() == wp::LogicInputKind::PaneButton);
    REQUIRE(in->target()->str() == "answers");
    REQUIRE(in->value()->str() == "b");
    REQUIRE(in->index() == -1);  // no prop set item
}

TEST_CASE("RoomClient sends no logic to a v0.1 room", "[room][logic]") {
    LogicRig r;
    r.join(r.frames.welcome_v2(5));
    REQUIRE(r.client.room_protocol() == 2);
    REQUIRE_FALSE(r.client.logic_input({LogicInputKind::Interact, "button", "", ""}));
    r.step(10);
    REQUIRE(r.ws.sent_of(wp::Message::LogicInput).empty());
}

TEST_CASE("Logic decoders take only their own message", "[logic]") {
    Frames f;
    const auto state = f.logic_state(false, "x", "1");
    const auto effect = f.logic_effect(wp::LogicEffectKind::Portal, "Gallery");
    LogicEffectData e;
    REQUIRE(decode_logic_state(state));
    REQUIRE_FALSE(decode_logic_state(effect));
    REQUIRE_FALSE(decode_logic_effect(state, e));
    REQUIRE(decode_logic_effect(effect, e));
    REQUIRE(e.kind == LogicEffectKind::Portal);
    std::vector<uint8_t> cut(state.begin(), state.begin() + state.size() / 2);
    REQUIRE_FALSE(decode_logic_state(cut));
    REQUIRE_FALSE(decode_logic_state({}));
}

TEST_CASE("RoomClient decodes build canvases and sends builds to a v5 room", "[room][logic][canvas]") {
    LogicRig r;
    r.join(r.frames.welcome(5, {}, 5));
    REQUIRE(r.client.room_protocol() == 5);
    std::vector<uint8_t> cells(24, 0);
    cells[3] = 2;
    r.ws.inbox.push_back(r.frames.canvas_state(encode_canvas_cells(cells)));
    const std::vector<uint8_t> edits = encode_canvas_edits(std::vector<CanvasEdit>{{3, 0}, {5, 4}});
    r.ws.inbox.push_back(r.frames.canvas_edits("bench1", 8, 2, 11, edits));
    r.ws.inbox.push_back(r.frames.canvas_edits("bench1", 9, 2, 12, {1, 2}));  // torn: dropped
    r.step();
    const auto ev = r.client.take_events();
    const RoomEvent* le = find(ev, RoomEvent::Type::Logic);
    REQUIRE(le);
    const auto& cs = le->logic->canvases;
    REQUIRE(cs.size() == 2);
    REQUIRE(cs[0].name == "bench1");
    REQUIRE(cs[0].rev == 7);
    REQUIRE(cs[0].size == std::array<int, 3>{4, 2, 3});
    REQUIRE(cs[0].has_cells);
    REQUIRE(cs[0].cells == cells);
    REQUIRE(cs[0].can_build);
    REQUIRE(cs[0].ghost == "blueprints/hut.vox");
    REQUIRE(cs[0].label == "Ada's hut");
    REQUIRE(cs[0].owner == "abcdefghijkl");
    REQUIRE_FALSE(cs[1].has_cells);
    REQUIRE(cs[1].mine);
    int batches = 0;
    for (const auto& e : ev) {
        if (e.type != RoomEvent::Type::CanvasEdits) continue;
        ++batches;
        REQUIRE(e.canvas_batches.size() == 1);
        REQUIRE(e.canvas_batches[0].canvas == "bench1");
        REQUIRE(e.canvas_batches[0].rev == 8);
        REQUIRE(e.canvas_batches[0].by == 2);
        REQUIRE(e.canvas_batches[0].seq == 11);
        REQUIRE(e.canvas_batches[0].edits == edits);
    }
    REQUIRE(batches == 1);

    LogicInputData build{LogicInputKind::Build, "bench1", "", ""};
    build.edits = edits;
    build.seq = 13;
    REQUIRE(r.client.logic_input(build));
    LogicInputData torn = build;
    torn.edits.pop_back();
    REQUIRE_FALSE(r.client.logic_input(torn));
    LogicInputData big = build;
    big.edits.assign(size_t(webspace::contract::kMaxBuildEdits + 1) * webspace::contract::kBuildEditBytes, 1);
    REQUIRE_FALSE(r.client.logic_input(big));
    r.step(10);
    const auto sent = r.ws.sent_of(wp::Message::LogicInput);
    REQUIRE(sent.size() == 1);
    const auto* in = sent[0]->message_as_LogicInput();
    REQUIRE(in->kind() == wp::LogicInputKind::Build);
    REQUIRE(in->seq() == 13);
    REQUIRE(std::vector<uint8_t>(in->edits()->begin(), in->edits()->end()) == edits);
}

TEST_CASE("RoomClient sends no builds to a room older than protocol 5", "[room][logic][canvas]") {
    LogicRig r;
    r.join(r.frames.welcome(5));
    LogicInputData build{LogicInputKind::Build, "bench1", "", ""};
    build.edits = {0, 0, 1};
    REQUIRE_FALSE(r.client.logic_input(build));
}
