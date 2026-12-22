#include <catch2/catch_test_macros.hpp>

#include <cstdint>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

#include "webspace/proto/webspace_generated.h"

namespace wp = webspace::proto;

namespace {

std::vector<std::uint8_t> read_hex(const char* path) {
    std::ifstream f(path);
    std::stringstream ss;
    ss << f.rdbuf();
    const std::string text = ss.str();
    std::vector<std::uint8_t> out;
    for (std::size_t i = 0; i + 1 < text.size(); i += 2) {
        if (text[i] == '\n') break;
        out.push_back(static_cast<std::uint8_t>(std::stoi(text.substr(i, 2), nullptr, 16)));
    }
    return out;
}

const wp::Envelope* verified(const std::uint8_t* data, std::size_t size) {
    flatbuffers::Verifier verifier(data, size);
    if (!wp::EnvelopeBufferHasIdentifier(data) || !wp::VerifyEnvelopeBuffer(verifier)) {
        return nullptr;
    }
    return wp::GetEnvelope(data);
}

}  // namespace

// proto/testdata/golden_welcome.hex was written by a version 3 server (Go
// goldenWelcome() in server/proto/messages_test.go); the values below match it,
// and newer readers must keep reading it.
TEST_CASE("Go-encoded Welcome decodes in C++", "[proto][golden]") {
    const auto bytes = read_hex(WEBSPACE_PROTO_TESTDATA "/golden_welcome.hex");
    REQUIRE(!bytes.empty());
    const auto* env = verified(bytes.data(), bytes.size());
    REQUIRE(env != nullptr);
    REQUIRE(env->version() == wp::ProtocolVersion::V3);
    const auto* w = env->message_as_Welcome();
    REQUIRE(w != nullptr);
    CHECK(w->your_id() == 7);
    CHECK(w->tick_rate() == 20);
    CHECK(w->server_time_us() == 1700000000000000ULL);
    CHECK(w->instance() == 2);
    CHECK(w->max_speed() == 6.5f);
    CHECK(w->bounds()->min().x() == -50.0f);
    CHECK(w->bounds()->max().y() == 30.0f);
    REQUIRE(w->users()->size() == 2);
    CHECK(w->users()->Get(0)->name()->str() == "Ada");
    CHECK(w->users()->Get(0)->avatar_url()->str() == "https://a.example/ada.glb");
    CHECK(w->users()->Get(1)->key()->str() == "k9");
    const auto* s = w->snapshot();
    CHECK(s->tick() == 100);
    CHECK(s->last_input_seq() == 3);
    REQUIRE(s->avatars()->size() == 2);
    const auto* a = s->avatars()->Get(0);
    CHECK(a->id() == 7);
    CHECK(a->pos().z() == 3);
    CHECK(a->vel().x() == -4);
    CHECK(a->rot() == 0x1234567u);
    CHECK(a->anim() == 2);
    CHECK(a->flags() == 1);
    CHECK(s->avatars()->Get(1)->pos().x() == 65535);
    REQUIRE(s->removed()->size() == 2);
    CHECK(s->removed()->Get(1) == 5);
    CHECK(w->protocol() == 3);
}

// proto/testdata/golden_logic_state.hex is written by the Go test
// TestGoldenLogicState from goldenLogicState() in server/proto/logic_test.go.
TEST_CASE("Go-encoded LogicState decodes in C++", "[proto][golden]") {
    const auto bytes = read_hex(WEBSPACE_PROTO_TESTDATA "/golden_logic_state.hex");
    REQUIRE(!bytes.empty());
    const auto* env = verified(bytes.data(), bytes.size());
    REQUIRE(env != nullptr);
    const auto* s = env->message_as_LogicState();
    REQUIRE(s != nullptr);
    CHECK(s->full());
    CHECK(s->paused());
    REQUIRE(s->vars()->size() == 2);
    CHECK(s->vars()->Get(1)->name()->str() == "names");
    CHECK(s->vars()->Get(1)->json()->str() == R"(["a","b"])");
    REQUIRE(s->players()->size() == 2);
    CHECK(s->players()->Get(0)->id() == 7);
    CHECK(s->players()->Get(0)->vars()->Get(0)->json()->str() == "500");
    CHECK(s->gone()->Get(0) == 4);
    CHECK(s->machines()->Get(0)->state()->str() == "asking");
    CHECK(s->timers()->Get(0)->end_us() == 1700000020000000ULL);
    CHECK_FALSE(s->timers()->Get(1)->running());
    const auto* gate = s->things()->Get(0);
    CHECK_FALSE(gate->visible());
    CHECK(gate->has_pos());
    CHECK(gate->pos()->y() == 3.0f);
    CHECK(gate->anim()->str() == "Open");
    CHECK(s->things()->Get(1)->visible());  // default true
    CHECK(s->lights()->Get(0)->color()->str() == "#ffd9a0");
    CHECK(s->lights()->Get(0)->energy() == 2.5f);
    CHECK(s->lights()->Get(1)->on());
    CHECK(s->panes()->Get(1)->personal());
    CHECK(env->version() == wp::ProtocolVersion::V3);
    CHECK(s->portals() == nullptr);  // a version 3 server sends none
}

// The same state from a version 4 server: portals too (goldenLogicStateV4).
TEST_CASE("Go-encoded version 4 LogicState decodes in C++", "[proto][golden]") {
    const auto bytes = read_hex(WEBSPACE_PROTO_TESTDATA "/golden_logic_state_v4.hex");
    REQUIRE(!bytes.empty());
    const auto* env = verified(bytes.data(), bytes.size());
    REQUIRE(env != nullptr);
    CHECK(env->version() == wp::ProtocolVersion::V4);
    const auto* s = env->message_as_LogicState();
    REQUIRE(s != nullptr);
    CHECK(s->lights()->Get(0)->energy() == 2.5f);
    REQUIRE(s->portals()->size() == 2);
    CHECK(s->portals()->Get(0)->name()->str() == "gallery_gate");
    CHECK_FALSE(s->portals()->Get(0)->active());
    CHECK(s->portals()->Get(1)->active());
    REQUIRE(s->npcs()->size() == 2);
    const auto* mabel = s->npcs()->Get(0);
    CHECK(mabel->name()->str() == "mabel");
    CHECK(mabel->avatar()->str() == "builtin:farmer");
    CHECK(mabel->yaw() == -90.0f);
    REQUIRE(mabel->route()->size() == 2);
    CHECK(mabel->route()->Get(1)->x() == 5.0f);
    CHECK(mabel->route_start_us() == 1700000000000000ULL);
    CHECK(mabel->say()->str() == "Hello!");
    CHECK_FALSE(s->npcs()->Get(1)->visible());
    CHECK(s->npcs()->Get(1)->route() == nullptr);
}

// Version 5 adds build canvases (goldenLogicStateV5).
TEST_CASE("Go-encoded version 5 LogicState decodes in C++", "[proto][golden]") {
    const auto bytes = read_hex(WEBSPACE_PROTO_TESTDATA "/golden_logic_state_v5.hex");
    REQUIRE(!bytes.empty());
    const auto* env = verified(bytes.data(), bytes.size());
    REQUIRE(env != nullptr);
    CHECK(env->version() == wp::ProtocolVersion::Current);
    const auto* s = env->message_as_LogicState();
    REQUIRE(s != nullptr);
    REQUIRE(s->npcs()->size() == 2);
    REQUIRE(s->canvases()->size() == 2);
    const auto* bench = s->canvases()->Get(0);
    CHECK(bench->name()->str() == "bench1");
    CHECK(bench->rev() == 12);
    CHECK(bench->size_x() == 16);
    CHECK(bench->has_cells());
    REQUIRE(bench->cells()->size() == 6);
    CHECK(bench->cells()->Get(3) == 3);
    CHECK(bench->can_build());
    CHECK(bench->mine());
    CHECK(bench->ghost()->str() == "blueprints/house.vox");
    CHECK(bench->label()->str() == "Ann's bench");
    CHECK(bench->owner()->str() == "abcdefghijkl");
    const auto* other = s->canvases()->Get(1);
    CHECK_FALSE(other->has_cells());
    CHECK(other->cells() == nullptr);
    CHECK(other->size_y() == 4);
    CHECK_FALSE(other->can_build());
}

TEST_CASE("Build input and canvas edits round-trip in C++", "[proto]") {
    flatbuffers::FlatBufferBuilder b(256);
    const std::vector<uint8_t> edits{1, 0, 3, 2, 1, 0};
    const auto in =
        wp::CreateLogicInputDirect(b, wp::LogicInputKind::Build, "bench1", nullptr, nullptr, -1, &edits, 77);
    wp::FinishEnvelopeBuffer(b,
                             wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::LogicInput, in.Union()));
    const auto* env = verified(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env != nullptr);
    const auto* li = env->message_as_LogicInput();
    REQUIRE(li != nullptr);
    CHECK(li->kind() == wp::LogicInputKind::Build);
    CHECK(li->seq() == 77);
    REQUIRE(li->edits()->size() == 6);
    CHECK(li->edits()->Get(2) == 3);

    b.Clear();
    std::vector<flatbuffers::Offset<wp::LogicCanvasBatch>> list{
        wp::CreateLogicCanvasBatchDirect(b, "bench1", 13, 7, 77, &edits)};
    const auto msg = wp::CreateLogicCanvasEditsDirect(b, &list);
    wp::FinishEnvelopeBuffer(
        b, wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::LogicCanvasEdits, msg.Union()));
    const auto* env2 = verified(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env2 != nullptr);
    const auto* ce = env2->message_as_LogicCanvasEdits();
    REQUIRE(ce != nullptr);
    REQUIRE(ce->batches()->size() == 1);
    CHECK(ce->batches()->Get(0)->rev() == 13);
    CHECK(ce->batches()->Get(0)->by() == 7);
    CHECK(ce->batches()->Get(0)->edits()->size() == 6);
}

TEST_CASE("Input and Snapshot round-trip in C++", "[proto]") {
    flatbuffers::FlatBufferBuilder b(256);
    const wp::AvatarState state(3, wp::QPos(10, 20, 30), wp::QVel(-1, 0, 1), 99, 4, 0);
    const auto input = wp::CreateInput(b, 12, 88, &state);
    wp::FinishEnvelopeBuffer(b, wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::Input, input.Union()));
    const auto* env = verified(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env != nullptr);
    REQUIRE(env->version() == wp::ProtocolVersion::Current);
    const auto* in = env->message_as_Input();
    REQUIRE(in != nullptr);
    CHECK(in->seq() == 12);
    CHECK(in->ack_tick() == 88);
    CHECK(in->state()->pos().y() == 20);
    CHECK(in->state()->vel().x() == -1);

    b.Clear();
    std::vector<wp::AvatarState> avatars(32, state);
    const auto snap = wp::CreateSnapshotDirect(b, 5, 4, 12, &avatars, nullptr);
    wp::FinishEnvelopeBuffer(b,
                             wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::Snapshot, snap.Union()));
    const auto* env2 = verified(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env2 != nullptr);
    const auto* s = env2->message_as_Snapshot();
    CHECK(s->avatars()->size() == 32);
    CHECK(s->baseline() == 4);
    // AvatarState is 22 bytes, padded to 24: 32 avatars fit in one small frame.
    CHECK(b.GetSize() < 32 * 24 + 96);
}

TEST_CASE("Chat with a string round-trips in C++", "[proto]") {
    flatbuffers::FlatBufferBuilder b(128);
    const auto chat = wp::CreateChatDirect(b, 4, "hi there");
    wp::FinishEnvelopeBuffer(b, wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::Chat, chat.Union()));
    const auto* env = verified(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env != nullptr);
    CHECK(env->message_as_Chat()->from() == 4);
    CHECK(env->message_as_Chat()->text()->str() == "hi there");
}
