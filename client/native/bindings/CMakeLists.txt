# The GDExtension library. Shared everywhere except iOS, where Apple forbids
# loading dynamic code at runtime and Godot links extensions statically.

if(WEBSPACE_PLATFORM STREQUAL "ios")
    add_library(webspace STATIC)
else()
    add_library(webspace SHARED)
endif()

target_sources(webspace PRIVATE
    src/asset_downloader.cpp
    src/asset_downloader.hpp
    src/core_bindings.cpp
    src/webspace_identity.cpp
    src/core_bindings.hpp
    src/deep_links.cpp
    src/deep_links.hpp
    src/device_accessibility.cpp
    src/device_accessibility.hpp
    src/device_thermal.cpp
    src/device_thermal.hpp
    src/godot_http.cpp
    src/godot_http.hpp
    src/godot_websocket.cpp
    src/godot_websocket.hpp
    src/places_store.cpp
    src/places_store.hpp
    src/register_types.cpp
    src/register_types.hpp
    src/room_connection.cpp
    src/room_connection.hpp
    src/run_lock.cpp
    src/run_lock.hpp
    src/space_navigator.cpp
    src/space_navigator.hpp
    src/webspace_canvas.cpp
    src/webspace_canvas.hpp
    src/webspace_voxel_world.cpp
    src/webspace_voxel_world.hpp
    src/webspace_info.cpp
    src/webspace_info.hpp
)
target_link_libraries(webspace PRIVATE webspace_core godot-cpp)
if(WIN32)
    target_link_libraries(webspace PRIVATE advapi32)  # RegGetValueW (text size)
endif()

# Per-OS hooks behind the deep_links, thermal and accessibility interfaces (CLAUDE.md rule 6).
if(WEBSPACE_PLATFORM STREQUAL "ios")
    enable_language(OBJCXX)
    target_sources(webspace PRIVATE src/platform/deep_links_ios.mm src/platform/device_thermal_ios.mm
        src/platform/device_accessibility_ios.mm)
    target_compile_definitions(webspace PRIVATE WEBSPACE_IOS)
    set_source_files_properties(src/platform/deep_links_ios.mm src/platform/device_thermal_ios.mm
        src/platform/device_accessibility_ios.mm
        PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
endif()

get_target_property(GODOTCPP_SUFFIX godot-cpp GODOTCPP_SUFFIX)
set(WEBSPACE_BIN_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../bin")

set_target_properties(webspace PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    PREFIX "lib"
    OUTPUT_NAME "webspace${GODOTCPP_SUFFIX}"
    LIBRARY_OUTPUT_DIRECTORY "$<1:${WEBSPACE_BIN_DIR}>"
    RUNTIME_OUTPUT_DIRECTORY "$<1:${WEBSPACE_BIN_DIR}>"
    ARCHIVE_OUTPUT_DIRECTORY "$<1:${WEBSPACE_BIN_DIR}>"
    PDB_OUTPUT_DIRECTORY "$<1:${WEBSPACE_BIN_DIR}>"
)

# iOS: Godot links the extension as one static archive, but a static library
# does not carry its dependencies. Merge webspace_core (with yyjson) and
# godot-cpp into libwebspace so the Xcode project needs only this file.
if(WEBSPACE_PLATFORM STREQUAL "ios")
    add_custom_command(TARGET webspace POST_BUILD
        COMMAND libtool -static -no_warning_for_no_symbols -o "$<TARGET_FILE:webspace>.merged"
                "$<TARGET_FILE:webspace>" "$<TARGET_FILE:webspace_core>" "$<TARGET_FILE:godot-cpp>"
        COMMAND ${CMAKE_COMMAND} -E rename "$<TARGET_FILE:webspace>.merged" "$<TARGET_FILE:webspace>"
        COMMENT "Merging webspace_core and godot-cpp into $<TARGET_FILE_NAME:webspace>"
        VERBATIM
    )
endif()
