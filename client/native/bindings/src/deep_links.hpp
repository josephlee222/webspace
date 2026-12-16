#pragma once
// Deep links (webspace://...) handed to the app by the OS while it runs.
//
// Platform code pushes into one process-wide inbox from whatever thread the
// OS calls it on; GDScript (client/platform/deep_links.gd) takes them on the
// main thread. Only iOS pushes from native code (platform/deep_links_ios.mm);
// Android and desktop read their links in GDScript and never need this.
//
//   for url in DeepLinkInbox.take(): runtime.open(url)

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <string>
#include <vector>

namespace webspace {

namespace deep_links {
inline constexpr size_t kMaxPending = 16;
inline constexpr size_t kMaxUrlBytes = 2048;
// Thread-safe. Drops links that are too long or past kMaxPending.
void push(std::string url);
std::vector<std::string> take_all();
// Installs the OS hook where one is needed (iOS); a no-op elsewhere.
void install_platform_hook();
}  // namespace deep_links

class DeepLinkInbox : public godot::Object {
    GDCLASS(DeepLinkInbox, godot::Object)

protected:
    static void _bind_methods();

public:
    // Links received since the last call, oldest first.
    static godot::PackedStringArray take();
    // For tests and for platforms that deliver links to GDScript first.
    static void push(const godot::String& url);
};

}  // namespace webspace
