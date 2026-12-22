#include <catch2/catch_test_macros.hpp>

#include <array>
#include <cstdint>
#include <cstdio>

#include "webspace/proto/webspace_generated.h"

namespace wp = webspace::proto;

namespace {

flatbuffers::DetachedBuffer encode_ping(std::uint64_t client_time_us) {
    flatbuffers::FlatBufferBuilder b(64);
    const auto ping = wp::CreatePing(b, client_time_us);
    const auto env = wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::Ping, ping.Union());
    wp::FinishEnvelopeBuffer(b, env);
    return b.Release();
}

// Go encoding of Ping(42); see server/proto/golden_test.go.
// clang-format off
constexpr std::array<std::uint8_t, 56> kGoldenPingFromGo = {
    0x18, 0x00, 0x00, 0x00, 0x57, 0x53, 0x50, 0x31, 0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x0a, 0x00, 0x0e, 0x00, 0x0c, 0x00, 0x0b, 0x00, 0x04, 0x00,
    0x0a, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
    0x03, 0x00, 0x06, 0x00, 0x0c, 0x00, 0x04, 0x00, 0x06, 0x00, 0x00, 0x00,
    0x2a, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
};
// clang-format on

const wp::Envelope* verify_and_get(const std::uint8_t* data, std::size_t size) {
    flatbuffers::Verifier verifier(data, size);
    if (!wp::EnvelopeBufferHasIdentifier(data) || !wp::VerifyEnvelopeBuffer(verifier)) {
        return nullptr;
    }
    return wp::GetEnvelope(data);
}

}  // namespace

TEST_CASE("Ping round-trips through an Envelope", "[proto]") {
    const auto buf = encode_ping(1234567890123ULL);
    const auto* env = verify_and_get(buf.data(), buf.size());
    REQUIRE(env != nullptr);
    REQUIRE(env->version() == wp::ProtocolVersion::Current);
    REQUIRE(env->message_type() == wp::Message::Ping);
    REQUIRE(env->message_as_Ping()->client_time_us() == 1234567890123ULL);
}

TEST_CASE("Pong round-trips through an Envelope", "[proto]") {
    flatbuffers::FlatBufferBuilder b(64);
    const auto pong = wp::CreatePong(b, 10, 20);
    wp::FinishEnvelopeBuffer(b, wp::CreateEnvelope(b, wp::ProtocolVersion::Current, wp::Message::Pong, pong.Union()));
    const auto* env = verify_and_get(b.GetBufferPointer(), b.GetSize());
    REQUIRE(env != nullptr);
    REQUIRE(env->message_as_Pong()->client_time_us() == 10);
    REQUIRE(env->message_as_Pong()->server_time_us() == 20);
}

TEST_CASE("Go-encoded Ping decodes in C++", "[proto][golden]") {
    const auto* env = verify_and_get(kGoldenPingFromGo.data(), kGoldenPingFromGo.size());
    REQUIRE(env != nullptr);
    REQUIRE(env->message_type() == wp::Message::Ping);
    REQUIRE(env->message_as_Ping()->client_time_us() == 42);
}

TEST_CASE("Verifier rejects garbage and truncated frames", "[proto]") {
    const std::array<std::uint8_t, 8> garbage = {1, 2, 3, 4, 'W', 'S', 'P', '1'};
    REQUIRE(verify_and_get(garbage.data(), garbage.size()) == nullptr);
    const auto buf = encode_ping(7);
    REQUIRE(verify_and_get(buf.data(), buf.size() / 2) == nullptr);
}

TEST_CASE("Print C++ golden bytes for the Go test", "[.golden-print]") {
    const auto buf = encode_ping(42);
    for (std::size_t i = 0; i < buf.size(); ++i) {
        std::printf("0x%02x,%s", buf.data()[i], (i % 12 == 11) ? "\n" : " ");
    }
    std::printf("\n");
}
