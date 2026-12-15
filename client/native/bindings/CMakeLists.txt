# The GDExtension library. Shared everywhere except iOS, where Apple forbids
# loading dynamic code at runtime and Godot links extensions statically.

if(WEBSPACE_PLATFORM STREQUAL "ios")
    add_library(webspace STATIC)
else()
    add_library(webspace SHARED)
endif()

target_sources(webspace PRIVATE
    src/register_types.cpp
    src/register_types.hpp
    src/webspace_info.cpp
    src/webspace_info.hpp
)
target_link_libraries(webspace PRIVATE webspace_core godot-cpp)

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

if(WEBSPACE_PLATFORM STREQUAL "macos")
    set_target_properties(webspace PROPERTIES
        OSX_ARCHITECTURES "arm64;x86_64"
    )
endif()
