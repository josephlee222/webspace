#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <random>

#include "webspace/core/presence.hpp"

using namespace webspace::core;

namespace {
ResolvedSnapshot walker(uint32_t tick, double speed) {
    ResolvedSnapshot s;
    s.tick = tick;
    RemoteAvatar a;
    a.id = 1;
    a.pose.pos = {static_cast<float>(tick * speed / 20), 0, 0};
    a.pose.vel = {static_cast<float>(speed), 0, 0};
    s.avatars.push_back(a);
    return s;
}
}  // namespace

TEST_CASE("Presence interpolates 100 ms behind", "[presence]") {
    PresenceBuffer buf;
    const int64_t t0 = 5'000'000;
    for (uint32_t tick = 1; tick <= 10; ++tick) buf.push(walker(tick, 2.0), t0 + tick * 50'000);
    std::vector<RemoteAvatar> out;
    // At the arrival of tick 10 the render tick is 8 (100 ms = 2 ticks).
    buf.sample(t0 + 10 * 50'000, out);
    REQUIRE(out.size() == 1);
    REQUIRE(std::abs(out[0].pose.pos[0] - 8 * 0.1f) < 1e-4);
    buf.sample(t0 + 10 * 50'000 + 25'000, out);
    REQUIRE(std::abs(out[0].pose.pos[0] - 8.5f * 0.1f) < 1e-4);
}

TEST_CASE("Presence shows no snapping at 150 ms jitter", "[presence]") {
    PresenceBuffer buf;
    std::mt19937 rng(42);
    std::uniform_int_distribution<int64_t> jitter(0, 150'000);
    const double speed = 4.5;  // running
    const int64_t t0 = 1'000'000;
    // Snapshots sent every 50 ms arrive 0..150 ms late, sometimes out of order.
    std::vector<std::pair<int64_t, uint32_t>> arrivals;
    for (uint32_t tick = 1; tick <= 400; ++tick) arrivals.push_back({t0 + tick * 50'000 + jitter(rng), tick});
    std::sort(arrivals.begin(), arrivals.end());
    size_t next = 0;
    std::vector<RemoteAvatar> out;
    float last = -1;
    float worst = 0;
    // Render at 60 fps; each frame the avatar should move about speed/60.
    for (int64_t now = t0 + 1'000'000; now < t0 + 19'000'000; now += 16'667) {
        while (next < arrivals.size() && arrivals[next].first <= now) {
            buf.push(walker(arrivals[next].second, speed), arrivals[next].first);
            ++next;
        }
        buf.sample(now, out);
        REQUIRE(out.size() == 1);
        if (last >= 0) worst = std::max(worst, std::abs((out[0].pose.pos[0] - last) - static_cast<float>(speed / 60)));
        last = out[0].pose.pos[0];
    }
    // A snap would be a jump of several centimetres in one frame.
    REQUIRE(worst < 0.01f);
}

TEST_CASE("Presence extrapolates briefly, then holds", "[presence]") {
    PresenceBuffer buf;
    buf.push(walker(1, 2.0), 0);
    buf.push(walker(2, 2.0), 50'000);
    std::vector<RemoteAvatar> out;
    buf.sample(50'000 + 100'000 + 100'000, out);  // render 2 ticks past the newest
    REQUIRE(std::abs(out[0].pose.pos[0] - (0.2f + 0.2f)) < 1e-4);
    buf.sample(5'000'000, out);  // far past: capped at 250 ms
    REQUIRE(std::abs(out[0].pose.pos[0] - (0.2f + 0.5f)) < 1e-4);
}

TEST_CASE("Presence handles joins, leaves and a restarted room", "[presence]") {
    PresenceBuffer buf;
    ResolvedSnapshot a = walker(1, 0);
    ResolvedSnapshot b = walker(2, 0);
    RemoteAvatar other;
    other.id = 7;
    other.pose.pos = {9, 0, 9};
    b.avatars.push_back(other);
    buf.push(a, 0);
    buf.push(b, 50'000);
    std::vector<RemoteAvatar> out;
    buf.sample(50'000 + 100'000 + 25'000, out);  // between 1 and 2 relative to delay
    REQUIRE(out.size() == 2);
    REQUIRE(out[1].pose.pos[0] == 9);  // newcomer appears in place
    buf.push(walker(3, 0), 100'000);
    buf.push(walker(2, 0), 100'000);     // late duplicate: ignored
    buf.push(walker(1, 0), 10'000'000);  // ticks restart after a reconnect... only if far behind
    REQUIRE_FALSE(buf.empty());
}
