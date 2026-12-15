#include "webspace_info.hpp"

#include <godot_cpp/core/class_db.hpp>

#include <string>

#include "webspace/core/version.hpp"

namespace webspace {

void WebspaceInfo::_bind_methods() {
    godot::ClassDB::bind_static_method("WebspaceInfo", godot::D_METHOD("version"), &WebspaceInfo::version);
}

godot::String WebspaceInfo::version() {
    const std::string v{core::version()};
    return godot::String::utf8(v.c_str());
}

}  // namespace webspace
