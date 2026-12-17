#pragma once

#include <godot_cpp/classes/object.hpp>

namespace webspace {

namespace accessibility {
// 1 when the OS asks for reduced motion, 0 when it does not, -1 when this
// OS has no such setting. One definition per platform.
int platform_reduce_motion();
// The OS text size as a multiplier of its default (Windows "Text size",
// iOS Dynamic Type), or a value <= 0 when this OS has no such setting.
double platform_font_scale();
}  // namespace accessibility

// OS accessibility settings the client follows (plan M6.15), behind one
// interface (CLAUDE.md rule 6). Android reads its setting from GDScript
// (client/platform/platform.gd) through JavaClassWrapper.
class DeviceAccessibility : public godot::Object {
    GDCLASS(DeviceAccessibility, godot::Object)

protected:
    static void _bind_methods();

public:
    static int reduce_motion();
    static double font_scale();
};

}  // namespace webspace
