#pragma once
// SpaceNavigator: resolves an address to a manifest on a worker thread
// (core::Navigator) and emits `resolved` on the main thread. A new
// navigate() cancels the one in flight; its result is never emitted.
//
// NavigationHistory wraps core::History for the shell's back/forward.

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <atomic>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "webspace/core/http.hpp"
#include "webspace/core/navigator.hpp"

namespace webspace {

class SpaceNavigator : public godot::RefCounted {
    GDCLASS(SpaceNavigator, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    SpaceNavigator();
    ~SpaceNavigator() override;

    // Returns a request id; resolved(id, result) follows unless cancelled.
    // result: { ok, error (code), message, http_status, url (normalised
    //   input), fragment, manifest (see WebspaceManifest.parse) }
    // site: the only origin to open from ("" any); an address elsewhere fails
    // as "other_site", with url saying where it is (core::Navigator).
    int64_t navigate(const godot::String& input, const godot::String& site);
    void cancel();
    bool is_busy() const;

private:
    struct Run {
        std::thread thread;
        std::atomic<bool> cancel{false};
        std::atomic<bool> done{false};
    };
    void reap(bool all);
    void emit_resolved(int64_t id, const godot::Dictionary& result);

    std::unique_ptr<core::HttpTransport> transport_;
    std::mutex mu_;
    std::vector<std::unique_ptr<Run>> runs_;
    std::shared_ptr<std::atomic<bool>> alive_;
    int64_t next_id_ = 1;
};

class NavigationHistory : public godot::RefCounted {
    GDCLASS(NavigationHistory, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    void visit(const godot::String& url);
    void replace(const godot::String& url);
    bool can_back() const { return h_.can_back(); }
    bool can_forward() const { return h_.can_forward(); }
    godot::String back();
    godot::String forward();
    godot::String current() const;
    void set_state(const godot::String& state);
    godot::String state() const;
    int64_t size() const { return static_cast<int64_t>(h_.size()); }

private:
    core::History h_;
};

}  // namespace webspace
