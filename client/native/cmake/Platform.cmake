# Works out the platform and architecture names used in library file names,
# matching the keys in webspace.gdextension (e.g. windows.x86_64, android.arm64).

if(EMSCRIPTEN)
    set(WEBSPACE_PLATFORM "web")
elseif(ANDROID)
    set(WEBSPACE_PLATFORM "android")
elseif(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(WEBSPACE_PLATFORM "ios")
elseif(APPLE)
    set(WEBSPACE_PLATFORM "macos")
elseif(WIN32)
    set(WEBSPACE_PLATFORM "windows")
else()
    set(WEBSPACE_PLATFORM "linux")
endif()

# Built on another kind of machine than it runs on, so without its tests.
if(WEBSPACE_PLATFORM STREQUAL "android" OR WEBSPACE_PLATFORM STREQUAL "ios" OR WEBSPACE_PLATFORM STREQUAL "web")
    set(WEBSPACE_CROSS_COMPILED ON)
else()
    set(WEBSPACE_CROSS_COMPILED OFF)
endif()

if(WEBSPACE_PLATFORM STREQUAL "macos")
    set(WEBSPACE_ARCH "universal")
elseif(WEBSPACE_PLATFORM STREQUAL "web")
    set(WEBSPACE_ARCH "wasm32")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)$" OR ANDROID_ABI STREQUAL "arm64-v8a")
    set(WEBSPACE_ARCH "arm64")
else()
    set(WEBSPACE_ARCH "x86_64")
endif()

message(STATUS "webspace: platform=${WEBSPACE_PLATFORM} arch=${WEBSPACE_ARCH}")
