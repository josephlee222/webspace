#pragma once

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/string.hpp>

namespace webspace {

/// Exposes build information from native/core to GDScript.
/// Usage: WebspaceInfo.version()
class WebspaceInfo : public godot::Object {
    GDCLASS(WebspaceInfo, godot::Object)

protected:
    static void _bind_methods();

public:
    static godot::String version();
};

}  // namespace webspace
