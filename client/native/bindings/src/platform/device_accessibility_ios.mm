// iOS: Settings > Accessibility > Motion > Reduce Motion, for
// DeviceAccessibility (plan M6.15).

#import <UIKit/UIKit.h>

#include "../device_accessibility.hpp"

int webspace::accessibility::platform_reduce_motion() {
    return UIAccessibilityIsReduceMotionEnabled() ? 1 : 0;
}
