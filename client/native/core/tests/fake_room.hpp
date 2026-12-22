#pragma once
// A scripted wsd for RoomClient tests: answers the session challenge over a
// fake HttpTransport (checking the signature) and plays the room side of a
// fake WebSocket.

#include <flatbuffers/flatbuffers.h>

#include <deque>
#include <map>
#include <string>
#include <vector>

#include "webspace/core/http.hpp"
#include "webspace/core/identity.hpp"
#include "webspace/core/session.hpp"
#include "webspace/core/websocket.hpp"
#include "webspace/proto/webspace_generated.h"

namespace webspace::test {

namespace wp = webspace::proto;

class FakeSessionServer : public core::HttpTransport {
public:
    std::string host = "rooms.example";
    std::string nonce = "n0nce";
    std::string required_password;  // non-empty: password space
    bool down = false;              // network failure
    std::string refuse;             // error code to answer verify with
    std::string last_key;
    int challenges = 0, verifies = 0;
    // Shared avatars: the verify answer's "avatars" (empty: not shared),
    // the files stored by hash, and what each upload carried.
    std::string avatars;
    std::map<std::string, std::string> stored;
    int heads = 0, puts = 0;
    std::string put_auth;
    int put_status = 201;      // answer to a PUT (e.g. 422 for over budget)
    bool header_token = true;  // answer "room_auth":"subprotocol" like wsd 0.2
    bool saves = false;        // answer "saves":true (the space keeps visitor data)
    int refuse_status = 403;   // HTTP status that goes with refuse

    core::HttpResult fetch(const core::HttpRequest& req, core::HttpSink& sink) override {
        if (down) return {core::HttpOutcome::Network, "connection refused"};
        core::HttpResponseHead head;
        std::string body;
        const std::string avatar_prefix = "https://" + host + "/api/avatars/";
        if (req.url.starts_with(avatar_prefix) && (req.method == "HEAD" || req.method == "PUT")) {
            const std::string id = req.url.substr(avatar_prefix.size());
            if (req.method == "HEAD") {
                ++heads;
                head.status = stored.contains(id) ? 200 : 404;
            } else {
                ++puts;
                put_auth = std::string(core::header(req.headers, "Authorization"));
                head.status = put_status;
                if (put_status == 201) {
                    stored[id] = req.body;
                } else {
                    body = R"({"error":"over_budget","message":"triangles is 40000, limit 32000"})";
                }
            }
        } else if (req.method != "POST") {
            head.status = 405;
        } else if (req.url == "https://" + host + "/api/session") {
            ++challenges;
            last_key = field(req.body, "key");
            head.status = 200;
            body = "{\"nonce\":\"" + nonce + "\",\"expires_in\":60}";
        } else if (req.url == "https://" + host + "/api/session/verify") {
            ++verifies;
            const auto key = core::base64url_decode(last_key);
            const auto sig = core::base64url_decode(field(req.body, "signature"));
            core::Identity::PublicKey pk{};
            core::Identity::Signature sg{};
            bool ok = key && sig && key->size() == 32 && sig->size() == 64 && field(req.body, "nonce") == nonce;
            if (ok) {
                std::copy(key->begin(), key->end(), pk.begin());
                std::copy(sig->begin(), sig->end(), sg.begin());
                const std::string msg = core::session_message(host, "/plaza", nonce);
                ok = core::Identity::verify(pk, {reinterpret_cast<const uint8_t*>(msg.data()), msg.size()}, sg);
            }
            if (!ok) {
                head.status = 401;
                body = R"({"error":"bad_signature","message":"bad"})";
            } else if (!refuse.empty()) {
                head.status = refuse_status;
                body = "{\"error\":\"" + refuse + "\",\"message\":\"refused\"}";
            } else if (!required_password.empty() && field(req.body, "password") != required_password) {
                head.status = 401;
                body = field(req.body, "password").empty() ? R"({"error":"password_required","message":"pw"})"
                                                           : R"({"error":"wrong_password","message":"pw"})";
            } else {
                head.status = 200;
                body = "{\"token\":\"tok\",\"expires_in\":3600,\"room\":\"wss://" + host + "/rt\"" +
                       (avatars.empty() ? std::string() : ",\"avatars\":\"" + avatars + "\"") +
                       (header_token ? ",\"room_auth\":\"subprotocol\"" : "") + (saves ? ",\"saves\":true" : "") + "}";
            }
        } else {
            head.status = 404;
        }
        sink.on_head(head);
        sink.on_body({reinterpret_cast<const uint8_t*>(body.data()), body.size()});
        return {core::HttpOutcome::Complete, {}};
    }

    // Minimal reader for the flat JSON objects the client sends.
    static std::string field(const std::string& json, const std::string& key) {
        const auto k = json.find("\"" + key + "\":\"");
        if (k == std::string::npos) return {};
        const auto start = k + key.size() + 4;
        return json.substr(start, json.find('"', start) - start);
    }
};

class FakeWs : public core::WsTransport {
public:
    core::WsState st = core::WsState::Closed;
    std::string url;
    std::vector<std::string> protocols;
    bool accept = true;                      // open() succeeds and the socket opens on poll()
    std::deque<std::vector<uint8_t>> inbox;  // server -> client
    std::vector<std::vector<uint8_t>> sent;  // client -> server
    int opens = 0;
    size_t stuck = 0;  // bytes the network does not take

    size_t unsent() override { return stuck; }
    bool open(const std::string& u, const std::vector<std::string>& p) override {
        url = u;
        protocols = p;
        ++opens;
        st = core::WsState::Connecting;
        return true;
    }
    void poll() override {
        if (st == core::WsState::Connecting) st = accept ? core::WsState::Open : core::WsState::Closed;
    }
    core::WsState state() override { return st; }
    bool receive(std::vector<uint8_t>& frame) override {
        if (inbox.empty()) return false;
        frame = std::move(inbox.front());
        inbox.pop_front();
        return true;
    }
    bool send(std::span<const uint8_t> frame) override {
        if (st != core::WsState::Open) return false;
        sent.emplace_back(frame.begin(), frame.end());
        return true;
    }
    void close() override { st = core::WsState::Closed; }

    // Frames the client sent, decoded.
    std::vector<const wp::Envelope*> sent_of(wp::Message type) const {
        std::vector<const wp::Envelope*> out;
        for (const auto& f : sent) {
            const auto* e = wp::GetEnvelope(f.data());
            if (e->message_type() == type) out.push_back(e);
        }
        return out;
    }
};

// Server-side frame builders.
struct Frames {
    flatbuffers::FlatBufferBuilder fb{1024};

    template <typename T>
    std::vector<uint8_t> finish(wp::Message type, flatbuffers::Offset<T> msg) {
        wp::FinishEnvelopeBuffer(fb, wp::CreateEnvelope(fb, wp::ProtocolVersion::Current, type, msg.Union()));
        std::vector<uint8_t> out(fb.GetBufferPointer(), fb.GetBufferPointer() + fb.GetSize());
        fb.Clear();
        return out;
    }

    std::vector<uint8_t> welcome(uint32_t id, std::vector<wp::AvatarState> avatars = {}, uint16_t protocol = 3) {
        const auto snap = wp::CreateSnapshotDirect(fb, 1, 0, 0, &avatars, nullptr);
        std::vector<flatbuffers::Offset<wp::UserInfo>> users{wp::CreateUserInfoDirect(fb, id, "me", "", "k")};
        const wp::Aabb box(wp::Vec3(-256, -64, -256), wp::Vec3(256, 192, 256));
        const auto w = wp::CreateWelcomeDirect(fb, id, 20, &box, 1000, 1, 10.0f, &users, snap, protocol);
        return finish(wp::Message::Welcome, w);
    }

    std::vector<uint8_t> snapshot(uint32_t tick, uint32_t baseline, std::vector<wp::AvatarState> avatars,
                                  std::vector<uint32_t> removed = {}) {
        const auto s = wp::CreateSnapshotDirect(fb, tick, baseline, 0, &avatars, &removed);
        return finish(wp::Message::Snapshot, s);
    }

    std::vector<uint8_t> chat(uint32_t from, const char* text) {
        return finish(wp::Message::Chat, wp::CreateChatDirect(fb, from, text));
    }

    std::vector<uint8_t> kick(wp::KickReason r) {
        return finish(wp::Message::Kick, wp::CreateKickDirect(fb, r, "bye"));
    }

    std::vector<uint8_t> welcome_v2(uint32_t id) {  // a v0.1 server: no protocol field
        const auto snap = wp::CreateSnapshotDirect(fb, 1, 0, 0, nullptr, nullptr);
        const wp::Aabb box(wp::Vec3(-256, -64, -256), wp::Vec3(256, 192, 256));
        return finish(wp::Message::Welcome, wp::CreateWelcomeDirect(fb, id, 20, &box, 1000, 1, 10.0f, nullptr, snap));
    }

    std::vector<uint8_t> logic_state(bool full, const char* var, const char* json) {
        std::vector<flatbuffers::Offset<wp::LogicValue>> vars{wp::CreateLogicValueDirect(fb, var, json)};
        std::vector<flatbuffers::Offset<wp::LogicMachine>> machines{wp::CreateLogicMachineDirect(fb, "game", "asking")};
        std::vector<flatbuffers::Offset<wp::LogicValue>> data{
            wp::CreateLogicValueDirect(fb, "choices", R"(["a","b"])")};
        std::vector<flatbuffers::Offset<wp::LogicPane>> panes{
            wp::CreateLogicPaneDirect(fb, "answers", true, true, &data)};
        const wp::Vec3 to(1, 2, 3);
        std::vector<flatbuffers::Offset<wp::LogicThing>> things{
            wp::CreateLogicThingDirect(fb, "gate", false, true, &to, 2.0f, 5000, "open", true, 6000)};
        std::vector<flatbuffers::Offset<wp::LogicLight>> lights{
            wp::CreateLogicLightDirect(fb, "lamps", true, "#ffcc00", false, 0)};
        std::vector<uint32_t> gone{9};
        std::vector<flatbuffers::Offset<wp::LogicPortal>> portals{
            wp::CreateLogicPortalDirect(fb, "gallery_gate", false)};
        std::vector<wp::Vec3> route{wp::Vec3(0, 0, -4), wp::Vec3(4, 0, -4)};
        const wp::Vec3 at(0, 0, 0);
        std::vector<flatbuffers::Offset<wp::LogicNpc>> npcs{wp::CreateLogicNpcDirect(
            fb, "pip", true, "builtin:explorer", &at, 90.0f, &route, 7000, 1.4f, "wave", 7000, "Hi!", 7000)};
        std::vector<flatbuffers::Offset<wp::LogicSetItem>> items{
            wp::CreateLogicSetItemDirect(fb, 4, "soil", "ada's plot"), wp::CreateLogicSetItemDirect(fb, 7, "", "")};
        std::vector<flatbuffers::Offset<wp::LogicSet>> sets{wp::CreateLogicSetDirect(fb, "plots", false, &items)};
        const auto st = wp::CreateLogicStateDirect(fb, full, &vars, nullptr, &gone, &machines, nullptr, &things,
                                                   &lights, &panes, false, &portals, &npcs, &sets);
        return finish(wp::Message::LogicState, st);
    }

    // Protocol 5: one canvas with cells (run-length bytes) and one with flags only.
    std::vector<uint8_t> canvas_state(const std::vector<uint8_t>& rle) {
        std::vector<flatbuffers::Offset<wp::LogicCanvas>> canvases{
            wp::CreateLogicCanvasDirect(fb, "bench1", 7, 4, 2, 3, true, &rle, true, false, "blueprints/hut.vox",
                                        "Ada's hut", "abcdefghijkl"),
            wp::CreateLogicCanvasDirect(fb, "bench2", 2, 4, 2, 3, false, nullptr, false, true)};
        const auto list = fb.CreateVector(canvases);
        wp::LogicStateBuilder b(fb);
        b.add_canvases(list);
        return finish(wp::Message::LogicState, b.Finish());
    }

    std::vector<uint8_t> canvas_edits(const char* canvas, uint32_t rev, uint32_t by, uint32_t seq,
                                      const std::vector<uint8_t>& edits) {
        std::vector<flatbuffers::Offset<wp::LogicCanvasBatch>> batches{
            wp::CreateLogicCanvasBatchDirect(fb, canvas, rev, by, seq, &edits)};
        return finish(wp::Message::LogicCanvasEdits, wp::CreateLogicCanvasEditsDirect(fb, &batches));
    }

    std::vector<uint8_t> logic_effect(wp::LogicEffectKind kind, const char* text) {
        return finish(wp::Message::LogicEffect, wp::CreateLogicEffectDirect(fb, kind, text, "", ""));
    }

    std::vector<uint8_t> pong(uint64_t client, uint64_t server) {
        return finish(wp::Message::Pong, wp::CreatePong(fb, client, server));
    }
};

}  // namespace webspace::test
