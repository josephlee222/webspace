#include "device_accessibility.hpp"

#include <godot_cpp/core/class_db.hpp>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

namespace webspace {

#if defined(_WIN32)
// Settings > Accessibility > Visual effects > Animation effects.
int accessibility::platform_reduce_motion() {
    BOOL animations = TRUE;
    if (!SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animations, 0)) {
        return -1;
    }
    return animations ? 0 : 1;
}
#elif !defined(WEBSPACE_IOS)
int accessibility::platform_reduce_motion() {
    return -1;
}
#endif

void DeviceAccessibility::_bind_methods() {
    godot::ClassDB::bind_static_method("DeviceAccessibility", godot::D_METHOD("reduce_motion"),
                                       &DeviceAccessibility::reduce_motion);
}

int DeviceAccessibility::reduce_motion() {
    return accessibility::platform_reduce_motion();
}

}  // namespace webspace
