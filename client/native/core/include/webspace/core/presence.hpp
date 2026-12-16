#pragma once
// PresenceBuffer: smooth remote avatars from 20 Hz snapshots (M4.8).
//
// Snapshots are shown `delay` behind the newest one, interpolating between
// the two around the render time. Tick-to-local-time is estimated from the
// earliest arrivals (a minimum filter), so network jitter adds latency only
// to late snapshots, not to the playback clock. When the render time runs
// past the newest snapshot (a late packet), avatars are extrapolated along
// their velocity for up to `max_extrapolate`, then held.

#include <cstdint>
#include <deque>
#include <vector>

#include "webspace/core/room_client.hpp"

namespace webspace::core {

class PresenceBuffer {
public:
    explicit PresenceBuffer(double tick_rate = 20, double delay_s = 0.1, double max_extrapolate_s = 0.25);

    void reset();
    void set_tick_rate(double rate);
    void push(ResolvedSnapshot snapshot, int64_t arrival_us);
    // Fills out with every avatar's pose at local time now_us (sorted by id).
    void sample(int64_t now_us, std::vector<RemoteAvatar>& out) const;
    // The render position in ticks, for tests and the debug overlay.
    double render_tick(int64_t now_us) const;
    bool empty() const { return snaps_.empty(); }

private:
    struct Arrival {
        uint32_t tick;
        int64_t base_us;  // arrival minus tick * period
    };
    double period_us_;
    double delay_us_;
    double max_extrapolate_us_;
    std::deque<ResolvedSnapshot> snaps_;  // ascending ticks
    std::deque<Arrival> arrivals_;
    // Playback clock: local time of tick 0, gliding from anchor to target.
    int64_t base_at(int64_t now_us) const;
    int64_t anchor_us_ = 0;
    int64_t anchor_time_us_ = 0;
    int64_t target_us_ = 0;
};

}  // namespace webspace::core
