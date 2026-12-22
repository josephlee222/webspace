configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/src/version_info.hpp.in
    ${CMAKE_CURRENT_BINARY_DIR}/generated/webspace/core/version_info.hpp
    @ONLY
)

# yyjson: a small, fast C JSON reader with no exceptions (godot-cpp builds
# without them). Its reader and writer (for GLB rewriting) compile straight into webspace_core, so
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

# QR Code generator: Nayuki's encoder in plain C, one file, compiled straight
# into webspace_core.
FetchContent_Declare(
    qrcodegen
    GIT_REPOSITORY https://github.com/nayuki/QR-Code-generator.git
    GIT_TAG 720f62bddb7226106071d4728c292cb1df519ceb # 1.8.0
    SOURCE_SUBDIR do-not-configure
)
FetchContent_MakeAvailable(qrcodegen)

# meshoptimizer: decoder only (EXT_meshopt_compression). Three
# plain C++ files compiled into webspace_core; the encoder lives in gltfpack
# (tools/pack), never in the app.
FetchContent_Declare(
    meshoptimizer
    GIT_REPOSITORY https://github.com/zeux/meshoptimizer.git
    GIT_TAG 9e1f07b159d3cb777f1c67ed31fc11fd117986f4 # v1.3
    SOURCE_SUBDIR do-not-configure
)
FetchContent_MakeAvailable(meshoptimizer)
set(WEBSPACE_MESHOPT_SOURCES
    ${meshoptimizer_SOURCE_DIR}/src/vertexcodec.cpp
    ${meshoptimizer_SOURCE_DIR}/src/indexcodec.cpp
    ${meshoptimizer_SOURCE_DIR}/src/vertexfilter.cpp
)

# The realtime protocol: generated FlatBuffers header and quantisation.
if(NOT TARGET webspace::proto)
    if(WEBSPACE_BUILD_TESTS AND NOT WEBSPACE_CROSS_COMPILED AND NOT WEBSPACE_FUZZ)
        set(WEBSPACE_PROTO_TESTS ON)
    endif()
    add_subdirectory(${CMAKE_CURRENT_SOURCE_DIR}/../../../proto/cpp ${CMAKE_BINARY_DIR}/webspace_proto)
endif()

add_library(webspace_core STATIC
    src/version.cpp
    src/url.cpp
    src/credentials.cpp
    src/sha256.cpp
    src/manifest.cpp
    src/cache.cpp
    src/download.cpp
    src/navigator.cpp
    src/identity.cpp
    src/root_identity.cpp
    src/handover.cpp
    src/qr.cpp
    src/bip39_english.cpp
    src/os_vault.cpp
    src/run_lock.cpp
    src/session.cpp
    src/room_client.cpp
    src/presence.cpp
    src/glb.cpp
    src/avatar.cpp
    src/places.cpp
    src/logic.cpp
    src/pane.cpp
    src/canvas.cpp
    src/vox.cpp
    src/voxedit.cpp
    src/voxsource.cpp
    ${yyjson_SOURCE_DIR}/src/yyjson.c
    ${WEBSPACE_MESHOPT_SOURCES}
    ${monocypher_SOURCE_DIR}/src/monocypher.c
    ${qrcodegen_SOURCE_DIR}/c/qrcodegen.c
    ${monocypher_SOURCE_DIR}/src/optional/monocypher-ed25519.c
)
set_source_files_properties(${yyjson_SOURCE_DIR}/src/yyjson.c PROPERTIES
    COMPILE_DEFINITIONS "YYJSON_DISABLE_UTILS=1;YYJSON_DISABLE_INCR_READER=1"
)
target_include_directories(webspace_core
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_BINARY_DIR}/generated
        ${yyjson_SOURCE_DIR}/src
        ${monocypher_SOURCE_DIR}/src
        ${monocypher_SOURCE_DIR}/src/optional
        ${meshoptimizer_SOURCE_DIR}/src
        ${qrcodegen_SOURCE_DIR}/c
)
target_link_libraries(webspace_core PUBLIC webspace::proto)
if(WIN32)
    target_link_libraries(webspace_core PUBLIC crypt32)  # DPAPI (os_vault.cpp)
endif()
target_compile_features(webspace_core PUBLIC cxx_std_20)

# Warnings for our C++ only (third-party sources compile quietly).
set_source_files_properties(${WEBSPACE_MESHOPT_SOURCES} PROPERTIES COMPILE_OPTIONS "$<IF:$<CXX_COMPILER_ID:MSVC>,/w,-w>")
if(MSVC)
    target_compile_options(webspace_core PRIVATE $<$<COMPILE_LANGUAGE:CXX>:/W4 /permissive->)
else()
    target_compile_options(webspace_core PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-Wall -Wextra -Wpedantic>)
endif()
