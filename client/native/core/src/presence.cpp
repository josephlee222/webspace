#include "webspace/core/presence.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace webspace::core {
namespace {
constexpr size_t kMaxSnaps = 32;
constexpr size_t kArrivalWindow = 60;  // about 3 s at 20 Hz

const RemoteAvatar* find(const ResolvedSnapshot& s, uint32_t id) {
    auto it = std::lower_bound(s.avatars.begin(), s.avatars.end(), id,
                               [](const RemoteAvatar& a, uint32_t v) { return a.id < v; });
    return it != s.avatars.end() && it->id == id ? &*it : nullptr;
}

std::array<float, 4> nlerp(std::array<float, 4> a, const std::array<float, 4>& b, float t) {
    const float dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
    if (dot < 0) {
        for (float& c : a) c = -c;  // take the short way round
    }
    std::array<float, 4> q;
    float n = 0;
    for (int i = 0; i < 4; ++i) {
        q[i] = a[i] + (b[i] - a[i]) * t;
        n += q[i] * q[i];
    }
    n = std::sqrt(n);
    if (n > 0) {
        for (float& c : q) c /= n;
    }
    return q;
}
}  // namespace

PresenceBuffer::PresenceBuffer(double tick_rate, double delay_s, double max_extrapolate_s)
    : period_us_(1e6 / tick_rate), delay_us_(delay_s * 1e6), max_extrapolate_us_(max_extrapolate_s * 1e6) {}

void PresenceBuffer::reset() {
    snaps_.clear();
    arrivals_.clear();
    anchor_us_ = anchor_time_us_ = target_us_ = 0;
}

void PresenceBuffer::set_tick_rate(double rate) {
    if (rate > 0) period_us_ = 1e6 / rate;
}

void PresenceBuffer::push(ResolvedSnapshot snapshot, int64_t arrival_us) {
    if (!snaps_.empty() && snapshot.tick <= snaps_.back().tick) {
        if (snapshot.tick + 1000 < snaps_.back().tick) {
            reset();  // a new room (reconnect): ticks started over
        } else {
            return;  // duplicate or out of order
        }
    }
    const int64_t base = arrival_us - static_cast<int64_t>(snapshot.tick * period_us_);
    arrivals_.push_back({snapshot.tick, base});
    while (arrivals_.size() > kArrivalWindow) arrivals_.pop_front();
    int64_t target = std::numeric_limits<int64_t>::max();
    for (const auto& a : arrivals_) target = std::min(target, a.base_us);
    // Glide the playback clock towards the estimate, running at most 3 %
    // fast or slow, so a new estimate never makes avatars jump; jump only
    // when far off (start, reconnect, long stall).
    if (snaps_.empty() || std::abs(target - base_at(arrival_us)) > 500'000) {
        anchor_us_ = target;
    } else {
        anchor_us_ = base_at(arrival_us);
    }
    anchor_time_us_ = arrival_us;
    target_us_ = target;
    snaps_.push_back(std::move(snapshot));
    while (snaps_.size() > kMaxSnaps) snaps_.pop_front();
}

int64_t PresenceBuffer::base_at(int64_t now_us) const {
    const int64_t room = std::max<int64_t>((now_us - anchor_time_us_) * 3 / 100, 0);
    return anchor_us_ + std::clamp<int64_t>(target_us_ - anchor_us_, -room, room);
}

double PresenceBuffer::render_tick(int64_t now_us) const {
    return (static_cast<double>(now_us - base_at(now_us)) - delay_us_) / period_us_;
}

void PresenceBuffer::sample(int64_t now_us, std::vector<RemoteAvatar>& out) const {
    out.clear();
    if (snaps_.empty()) return;
    const double t = render_tick(now_us);
    // b: first snapshot at or after t; a: the one before it.
    size_t bi = 0;
    while (bi < snaps_.size() && snaps_[bi].tick < t) ++bi;
    if (bi == snaps_.size()) {
        // Past the newest: extrapolate along velocity, for a while.
        const ResolvedSnapshot& last = snaps_.back();
        const double ahead = std::min((t - last.tick) * period_us_, max_extrapolate_us_) / 1e6;
        out = last.avatars;
        for (auto& a : out) {
            for (int i = 0; i < 3; ++i) a.pose.pos[i] += static_cast<float>(a.pose.vel[i] * ahead);
        }
        return;
    }
    const ResolvedSnapshot& b = snaps_[bi];
    if (bi == 0) {
        out = b.avatars;  // before everything we have: hold the oldest
        return;
    }
    const ResolvedSnapshot& a = snaps_[bi - 1];
    const float f = static_cast<float>((t - a.tick) / static_cast<double>(b.tick - a.tick));
    out.reserve(b.avatars.size());
    for (const RemoteAvatar& rb : b.avatars) {
        const RemoteAvatar* ra = find(a, rb.id);
        if (!ra) {
            out.push_back(rb);  // just arrived: appear where it is
            continue;
        }
        RemoteAvatar r = rb;
        for (int i = 0; i < 3; ++i) {
            r.pose.pos[i] = ra->pose.pos[i] + (rb.pose.pos[i] - ra->pose.pos[i]) * f;
            r.pose.vel[i] = ra->pose.vel[i] + (rb.pose.vel[i] - ra->pose.vel[i]) * f;
        }
        r.pose.rot = nlerp(ra->pose.rot, rb.pose.rot, f);
        const auto& near = f < 0.5f ? *ra : rb;
        r.pose.anim = near.pose.anim;
        r.pose.flags = near.pose.flags;
        out.push_back(r);
    }
}

}  // namespace webspace::core
