#include "register_types.hpp"

#include <gdextension_interface.h>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>

#include "asset_downloader.hpp"
#include "core_bindings.hpp"
#include "deep_links.hpp"
#include "device_accessibility.hpp"
#include "device_thermal.hpp"
#include "places_store.hpp"
#include "room_connection.hpp"
#include "run_lock.hpp"
#include "space_navigator.hpp"
#include "webspace_canvas.hpp"
#include "webspace_identity.hpp"
#include "webspace_info.hpp"
#include "webspace_voxel_world.hpp"

void initialize_webspace_module(godot::ModuleInitializationLevel level) {
    if (level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    GDREGISTER_CLASS(webspace::WebspaceInfo);
    GDREGISTER_CLASS(webspace::WebspaceUrl);
    GDREGISTER_CLASS(webspace::WebspaceManifest);
    GDREGISTER_CLASS(webspace::WebspaceGlb);
    GDREGISTER_CLASS(webspace::WebspaceAvatar);
    GDREGISTER_CLASS(webspace::WebspacePane);
    GDREGISTER_CLASS(webspace::WebspaceIdentity);
    GDREGISTER_CLASS(webspace::AssetDownloader);
    GDREGISTER_CLASS(webspace::SpaceNavigator);
    GDREGISTER_CLASS(webspace::NavigationHistory);
    GDREGISTER_CLASS(webspace::DeepLinkInbox);
    GDREGISTER_CLASS(webspace::DeviceThermal);
    GDREGISTER_CLASS(webspace::DeviceAccessibility);
    GDREGISTER_CLASS(webspace::PlacesStore);
    GDREGISTER_CLASS(webspace::RoomConnection);
    GDREGISTER_CLASS(webspace::WebspaceRunLock);
    GDREGISTER_CLASS(webspace::WebspaceCanvas);
    GDREGISTER_CLASS(webspace::WebspaceVoxelWorld);
    webspace::deep_links::install_platform_hook();
}

void uninitialize_webspace_module(godot::ModuleInitializationLevel level) {
    if (level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
}

extern "C" {

GDExtensionBool GDE_EXPORT webspace_library_init(GDExtensionInterfaceGetProcAddress get_proc_address,
                                                 GDExtensionClassLibraryPtr library,
                                                 GDExtensionInitialization* initialization) {
    godot::GDExtensionBinding::InitObject init_obj(get_proc_address, library, initialization);
    init_obj.register_initializer(initialize_webspace_module);
    init_obj.register_terminator(uninitialize_webspace_module);
    init_obj.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_obj.init();
}

}  // extern "C"
