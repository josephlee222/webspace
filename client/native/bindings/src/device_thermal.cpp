#include "device_thermal.hpp"

#include <godot_cpp/core/class_db.hpp>

namespace webspace {

#if !defined(WEBSPACE_IOS)
int thermal::platform_state() {
    return -1;
}
#endif

void DeviceThermal::_bind_methods() {
    godot::ClassDB::bind_static_method("DeviceThermal", godot::D_METHOD("state"), &DeviceThermal::state);
}

int DeviceThermal::state() {
    return thermal::platform_state();
}

}  // namespace webspace
