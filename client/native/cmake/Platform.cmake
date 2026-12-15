# Works out the platform and architecture names used in library file names,
# matching the keys in webspace.gdextension (e.g. windows.x86_64, android.arm64).

if(ANDROID)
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

if(WEBSPACE_PLATFORM STREQUAL "android" OR WEBSPACE_PLATFORM STREQUAL "ios")
    set(WEBSPACE_PLATFORM_IS_MOBILE ON)
else()
    set(WEBSPACE_PLATFORM_IS_MOBILE OFF)
endif()

if(WEBSPACE_PLATFORM STREQUAL "macos")
    set(WEBSPACE_ARCH "universal")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)$" OR ANDROID_ABI STREQUAL "arm64-v8a")
    set(WEBSPACE_ARCH "arm64")
else()
    set(WEBSPACE_ARCH "x86_64")
endif()

message(STATUS "webspace: platform=${WEBSPACE_PLATFORM} arch=${WEBSPACE_ARCH}")
