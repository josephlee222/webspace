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

// Settings > Accessibility > Text size (100 to 225 percent).
double accessibility::platform_font_scale() {
    DWORD percent = 0;
    DWORD size = sizeof(percent);
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Accessibility", L"TextScaleFactor", RRF_RT_REG_DWORD,
                     nullptr, &percent, &size) != ERROR_SUCCESS) {
        return 1.0;  // never changed: the default size
    }
    return percent / 100.0;
}
#elif !defined(WEBSPACE_IOS)
int accessibility::platform_reduce_motion() {
    return -1;
}

double accessibility::platform_font_scale() {
    return -1.0;
}
#endif

void DeviceAccessibility::_bind_methods() {
    godot::ClassDB::bind_static_method("DeviceAccessibility", godot::D_METHOD("reduce_motion"),
                                       &DeviceAccessibility::reduce_motion);
    godot::ClassDB::bind_static_method("DeviceAccessibility", godot::D_METHOD("font_scale"),
                                       &DeviceAccessibility::font_scale);
}

int DeviceAccessibility::reduce_motion() {
    return accessibility::platform_reduce_motion();
}

double DeviceAccessibility::font_scale() {
    return accessibility::platform_font_scale();
}

}  // namespace webspace
