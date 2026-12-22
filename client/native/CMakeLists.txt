cmake_minimum_required(VERSION 3.28)

# iOS: CMake does not always turn an SDK name ("iphoneos") into a path with
# the Ninja generator, so resolve it with xcrun before project() runs.
if(CMAKE_SYSTEM_NAME STREQUAL "iOS" AND CMAKE_OSX_SYSROOT AND NOT IS_ABSOLUTE "${CMAKE_OSX_SYSROOT}")
    execute_process(
        COMMAND xcrun --sdk ${CMAKE_OSX_SYSROOT} --show-sdk-path
        OUTPUT_VARIABLE _webspace_sdk_path
        OUTPUT_STRIP_TRAILING_WHITESPACE
        COMMAND_ERROR_IS_FATAL ANY
    )
    set(CMAKE_OSX_SYSROOT "${_webspace_sdk_path}" CACHE PATH "iOS SDK path" FORCE)
endif()

# The app's version (core::version(): Hello.client_version, the HTTP
# User-Agent, manifest minClient) comes from the repo's VERSION file, which
# `build.py version --set` and the release workflow write. Before 0.3.0 it
# was a fixed 0.1.0 here, so every released app reported 0.1.0.
set(WEBSPACE_VERSION_FILE "${CMAKE_CURRENT_SOURCE_DIR}/../../VERSION")
if(NOT EXISTS "${WEBSPACE_VERSION_FILE}")
    message(FATAL_ERROR "VERSION not found at ${WEBSPACE_VERSION_FILE}")
endif()
file(STRINGS "${WEBSPACE_VERSION_FILE}" WEBSPACE_VERSION LIMIT_COUNT 1 REGEX "^[0-9]+\\.[0-9]+\\.[0-9]+$")
if(NOT WEBSPACE_VERSION)
    message(FATAL_ERROR "VERSION must hold MAJOR.MINOR.PATCH")
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${WEBSPACE_VERSION_FILE}")

project(webspace_native VERSION ${WEBSPACE_VERSION} LANGUAGES C CXX)

# ---------------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------------
option(WEBSPACE_BUILD_BINDINGS "Build the Godot GDExtension (needs godot-cpp)" ON)
option(WEBSPACE_BUILD_TESTS "Build Catch2 unit tests for native/core" ON)
option(WEBSPACE_FUZZ "Build libFuzzer targets for native/core (clang only)" OFF)
set(WEBSPACE_GODOT_TARGET "template_debug" CACHE STRING "godot-cpp target: template_debug | template_release | editor")

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# No C++ modules here: without this CMake scans every file for them first, and
# Emscripten's scanner has no system headers until something was compiled.
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# MSVC: link the static release C++ runtime (/MT) in every configuration,
# matching godot-cpp, which uses /MT even for Debug builds. Must be set before
# any target so core, bindings and tests agree (else LNK2038 RuntimeLibrary /
# _ITERATOR_DEBUG_LEVEL mismatches).
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

include(FetchContent)
include(cmake/Platform.cmake)

# Before any add_subdirectory, so ctest also finds tests in subprojects
# (the protocol round-trips under proto/cpp).
if(WEBSPACE_BUILD_TESTS AND NOT WEBSPACE_CROSS_COMPILED)
    enable_testing()
endif()

if(WEBSPACE_FUZZ)
    if(NOT CMAKE_CXX_COMPILER_ID MATCHES "Clang")
        message(FATAL_ERROR "WEBSPACE_FUZZ needs clang (libFuzzer)")
    endif()
    # Instrument everything, so coverage reaches into webspace_core.
    add_compile_options(-fsanitize=fuzzer-no-link,address,undefined -fno-sanitize-recover=undefined -g)
    add_link_options(-fsanitize=address,undefined)
endif()

# ---------------------------------------------------------------------------
# core: plain C++20, never includes Godot headers (see CLAUDE.md rule 3)
# ---------------------------------------------------------------------------
add_subdirectory(core)

# ---------------------------------------------------------------------------
# bindings: the GDExtension library loaded by Godot
# ---------------------------------------------------------------------------
if(WEBSPACE_BUILD_BINDINGS)
    FetchContent_Declare(
        godot-cpp
        GIT_REPOSITORY https://github.com/godotengine/godot-cpp.git
        GIT_TAG 10.0.1-stable
        GIT_SHALLOW TRUE
        EXCLUDE_FROM_ALL
    )
    set(GODOTCPP_API_VERSION "4.8" CACHE STRING "" FORCE)
    set(GODOTCPP_TARGET "${WEBSPACE_GODOT_TARGET}" CACHE STRING "" FORCE)
    FetchContent_MakeAvailable(godot-cpp)
    add_subdirectory(bindings)
endif()

if(WEBSPACE_FUZZ)
    add_subdirectory(core/fuzz)
endif()

# ---------------------------------------------------------------------------
# tests
# ---------------------------------------------------------------------------
if(WEBSPACE_BUILD_TESTS AND NOT WEBSPACE_CROSS_COMPILED)
    FetchContent_Declare(
        Catch2
        GIT_REPOSITORY https://github.com/catchorg/Catch2.git
        GIT_TAG v3.16.1
        GIT_SHALLOW TRUE
        EXCLUDE_FROM_ALL
    )
    FetchContent_MakeAvailable(Catch2)
    list(APPEND CMAKE_MODULE_PATH ${catch2_SOURCE_DIR}/extras)
    include(Catch)
    add_subdirectory(core/tests)
endif()
