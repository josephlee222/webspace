configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/src/version_info.hpp.in
    ${CMAKE_CURRENT_BINARY_DIR}/generated/webspace/core/version_info.hpp
    @ONLY
)

# yyjson: a small, fast C JSON reader with no exceptions (godot-cpp builds
# without them). Only its reader is compiled, straight into webspace_core, so
# there is no extra archive to link on any platform.
FetchContent_Declare(
    yyjson
    GIT_REPOSITORY https://github.com/ibireme/yyjson.git
    GIT_TAG 138b4a7e757426bbbaa11ca37f257ce8d8489007 # 0.13.0
    SOURCE_SUBDIR do-not-configure
)
FetchContent_MakeAvailable(yyjson)

# Monocypher: small audited public-domain/BSD crypto in plain C; Ed25519
# (with SHA-512, RFC 8032) comes from its optional file. Compiled straight
# into webspace_core like yyjson.
FetchContent_Declare(
    monocypher
    GIT_REPOSITORY https://github.com/LoupVaillant/Monocypher.git
    GIT_TAG 0d85f98c9d9b0227e42cf795cb527dff372b40a4 # 4.0.2
    SOURCE_SUBDIR do-not-configure
)
FetchContent_MakeAvailable(monocypher)

# The realtime protocol: generated FlatBuffers header and quantisation.
if(NOT TARGET webspace::proto)
    if(WEBSPACE_BUILD_TESTS AND NOT WEBSPACE_PLATFORM_IS_MOBILE AND NOT WEBSPACE_FUZZ)
        set(WEBSPACE_PROTO_TESTS ON)
    endif()
    add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/../../../proto/cpp ${CMAKE_BINARY_DIR}/webspace_proto)
endif()

add_library(webspace_core STATIC
    src/version.cpp
    src/url.cpp
    src/sha256.cpp
    src/manifest.cpp
    src/cache.cpp
    src/download.cpp
    src/navigator.cpp
    src/identity.cpp
    src/session.cpp
    src/room_client.cpp
    src/presence.cpp
    ${yyjson_SOURCE_DIR}/src/yyjson.c
    ${monocypher_SOURCE_DIR}/src/monocypher.c
    ${monocypher_SOURCE_DIR}/src/optional/monocypher-ed25519.c
)
set_source_files_properties(${yyjson_SOURCE_DIR}/src/yyjson.c PROPERTIES
    COMPILE_DEFINITIONS "YYJSON_DISABLE_WRITER=1;YYJSON_DISABLE_UTILS=1;YYJSON_DISABLE_INCR_READER=1"
)
target_include_directories(webspace_core
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_BINARY_DIR}/generated
        ${yyjson_SOURCE_DIR}/src
        ${monocypher_SOURCE_DIR}/src
        ${monocypher_SOURCE_DIR}/src/optional
)
target_link_libraries(webspace_core PUBLIC webspace::proto)
target_compile_features(webspace_core PUBLIC cxx_std_20)

# Warnings for our C++ only; yyjson is third-party C.
if(MSVC)
    target_compile_options(webspace_core PRIVATE $<$<COMPILE_LANGUAGE:CXX>:/W4 /permissive->)
else()
    target_compile_options(webspace_core PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-Wall -Wextra -Wpedantic>)
endif()
