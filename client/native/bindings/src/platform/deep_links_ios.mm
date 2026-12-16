// iOS: receives webspace:// links (CFBundleURLTypes in the export preset)
// and queues them in the DeepLinkInbox.
//
// Godot's GDTAppDelegate forwards UIApplication and UIScene callbacks to
// registered services. A service must be registered before the first scene
// connects, because a cold-start link arrives only in willConnectToSession's
// connectionOptions. Static initialisers run after every +load in the image
// (GDTAppDelegate's +load creates the service list) and before main(), so
// a constructor function is early enough. Classes are looked up by name so
// this file needs no Godot headers.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#include "../deep_links.hpp"

@interface WSDeepLinkService : NSObject <UIApplicationDelegate, UIWindowSceneDelegate>
@end

@implementation WSDeepLinkService

static BOOL ws_take(NSURL* url) {
    if (url == nil || [url.scheme caseInsensitiveCompare:@"webspace"] != NSOrderedSame) return NO;
    const char* s = url.absoluteString.UTF8String;
    if (s != nullptr) webspace::deep_links::push(s);
    return YES;
}

- (BOOL)application:(UIApplication*)app
            openURL:(NSURL*)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id>*)options {
    return ws_take(url);
}

- (void)scene:(UIScene*)scene
    willConnectToSession:(UISceneSession*)session
                 options:(UISceneConnectionOptions*)connectionOptions API_AVAILABLE(ios(13.0)) {
    for (UIOpenURLContext* ctx in connectionOptions.URLContexts) ws_take(ctx.URL);
}

- (void)scene:(UIScene*)scene openURLContexts:(NSSet<UIOpenURLContext*>*)URLContexts API_AVAILABLE(ios(13.0)) {
    for (UIOpenURLContext* ctx in URLContexts) ws_take(ctx.URL);
}

@end

static WSDeepLinkService* g_service = nil;

__attribute__((constructor)) static void ws_register_deep_link_service() {
    Class delegate = NSClassFromString(@"GDTAppDelegate");
    SEL add = NSSelectorFromString(@"addService:");
    if (delegate == nil || ![delegate respondsToSelector:add]) {
        NSLog(@"webspace: GDTAppDelegate.addService: not found; webspace:// links are off");
        return;
    }
    g_service = [WSDeepLinkService new];
    ((void (*)(id, SEL, id))[delegate methodForSelector:add])(delegate, add, g_service);
}

namespace webspace::deep_links {
// Referenced from register_types.cpp so the linker keeps this object file
// (and its constructor) when it pulls libwebspace.a into the app.
void install_platform_hook() {
    if (g_service == nil) ws_register_deep_link_service();
}
}  // namespace webspace::deep_links
