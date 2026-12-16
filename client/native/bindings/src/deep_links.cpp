#include "deep_links.hpp"

#include <godot_cpp/core/class_db.hpp>

#include <mutex>

#include "core_bindings.hpp"

namespace webspace {

namespace deep_links {
namespace {
std::mutex g_mu;
std::vector<std::string>& pending() {
    static std::vector<std::string> v;  // constructed on first use: safe from static constructors
    return v;
}
}  // namespace

void push(std::string url) {
    if (url.empty() || url.size() > kMaxUrlBytes) return;
    std::lock_guard lock(g_mu);
    if (pending().size() >= kMaxPending) return;
    pending().push_back(std::move(url));
}

std::vector<std::string> take_all() {
    std::lock_guard lock(g_mu);
    std::vector<std::string> out;
    out.swap(pending());
    return out;
}

#if !(defined(__APPLE__) && defined(WEBSPACE_IOS))
void install_platform_hook() {}
#endif
}  // namespace deep_links

void DeepLinkInbox::_bind_methods() {
    godot::ClassDB::bind_static_method("DeepLinkInbox", godot::D_METHOD("take"), &DeepLinkInbox::take);
    godot::ClassDB::bind_static_method("DeepLinkInbox", godot::D_METHOD("push", "url"), &DeepLinkInbox::push);
}

godot::PackedStringArray DeepLinkInbox::take() {
    godot::PackedStringArray out;
    for (auto& url : deep_links::take_all()) out.push_back(to_godot(url));
    return out;
}

void DeepLinkInbox::push(const godot::String& url) {
    deep_links::push(to_std(url));
}

}  // namespace webspace
