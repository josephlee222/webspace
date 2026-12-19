#include "run_lock.hpp"

#include <godot_cpp/core/class_db.hpp>

#include "core_bindings.hpp"

using godot::D_METHOD;

namespace webspace {

void WebspaceRunLock::_bind_methods() {
    godot::ClassDB::bind_method(D_METHOD("acquire", "path"), &WebspaceRunLock::acquire);
    godot::ClassDB::bind_method(D_METHOD("release"), &WebspaceRunLock::release);
    godot::ClassDB::bind_method(D_METHOD("is_held"), &WebspaceRunLock::is_held);
    godot::ClassDB::bind_static_method("WebspaceRunLock", D_METHOD("busy", "path"), &WebspaceRunLock::busy);
}

bool WebspaceRunLock::acquire(const godot::String& path) {
    return lock_.acquire(to_path(path));
}

void WebspaceRunLock::release() {
    lock_.release();
}

bool WebspaceRunLock::is_held() const {
    return lock_.held();
}

bool WebspaceRunLock::busy(const godot::String& path) {
    return core::run_lock_busy(to_path(path));
}

}  // namespace webspace
