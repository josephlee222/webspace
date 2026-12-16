// iOS: NSProcessInfo.thermalState for DeviceThermal (plan M5.9). The values
// line up with Thermal.State in client/platform/thermal.gd.

#import <Foundation/Foundation.h>

#include "../device_thermal.hpp"

int webspace::thermal::platform_state() {
    switch (NSProcessInfo.processInfo.thermalState) {
        case NSProcessInfoThermalStateNominal:
            return 0;
        case NSProcessInfoThermalStateFair:
            return 1;
        case NSProcessInfoThermalStateSerious:
            return 2;
        case NSProcessInfoThermalStateCritical:
            return 3;
    }
    return -1;
}
