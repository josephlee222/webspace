// iOS: Settings > Accessibility > Motion > Reduce Motion and Display &
// Text Size > Larger Text, for DeviceAccessibility (plan M6.15, K3).

#import <UIKit/UIKit.h>

#include "../device_accessibility.hpp"

int webspace::accessibility::platform_reduce_motion() {
    return UIAccessibilityIsReduceMotionEnabled() ? 1 : 0;
}

// Body text is 17 pt at the default Dynamic Type size.
double webspace::accessibility::platform_font_scale() {
    return [UIFont preferredFontForTextStyle:UIFontTextStyleBody].pointSize / 17.0;
}
