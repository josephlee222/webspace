#pragma once
// Device thermal state for GDScript (client/platform/thermal.gd, plan M5.9).
// iOS reads NSProcessInfo.thermalState (platform/device_thermal_ios.mm);
// other platforms return -1 here (Android is read from GDScript).
//
//   DeviceThermal.state()  # -1 unknown, 0 nominal, 1 fair, 2 serious, 3 critical

#include <godot_cpp/classes/object.hpp>

namespace webspace {

namespace thermal {
int platform_state();
}

class DeviceThermal : public godot::Object {
    GDCLASS(DeviceThermal, godot::Object)

protected:
    static void _bind_methods();

public:
    static int state();
};

}  // namespace webspace
