#pragma once
// An OS file lock for GDScript (core RunLock, v0.3.1 M19.25), used by
// client/platform/run_marker.gd. The OS lets go of it when the process
// ends, crash or kill included.
//
//   var lock := WebspaceRunLock.new()
//   if lock.acquire(ProjectSettings.globalize_path(path)): ...
//   WebspaceRunLock.busy(path)   # held by another instance right now

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/string.hpp>

#include "webspace/core/run_lock.hpp"

namespace webspace {

class WebspaceRunLock : public godot::RefCounted {
    GDCLASS(WebspaceRunLock, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    bool acquire(const godot::String& path);
    void release();
    bool is_held() const;
    static bool busy(const godot::String& path);

private:
    core::RunLock lock_;
};

}  // namespace webspace
