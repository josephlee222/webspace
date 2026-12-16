# C++ side of the 3D Webspace protocol.
#
# Use from another CMake project:
#   add_subdirectory(<repo>/proto/cpp ${CMAKE_BINARY_DIR}/webspace_proto)
#   target_link_libraries(my_target PRIVATE webspace::proto)
#
# Tests run with the native ones: python tools/build.py test core

cmake_minimum_required(VERSION 3.28)
project(webspace_proto LANGUAGES CXX)

include(FetchContent)

FetchContent_Declare(
    flatbuffers
    GIT_REPOSITORY https://github.com/google/flatbuffers.git
    GIT_TAG v26.12.11
    GIT_SHALLOW TRUE
    SOURCE_SUBDIR do-not-build  # headers only: no flatc, no library build
)
FetchContent_MakeAvailable(flatbuffers)

add_library(webspace_proto INTERFACE)
add_library(webspace::proto ALIAS webspace_proto)
target_include_directories(webspace_proto INTERFACE
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${flatbuffers_SOURCE_DIR}/include
)
target_compile_features(webspace_proto INTERFACE cxx_std_17)

# Tests build standalone, or inside client/native (which turns this on with
# its own tests, so one ctest run covers both).
option(WEBSPACE_PROTO_TESTS "Build the protocol round-trip tests" ${PROJECT_IS_TOP_LEVEL})
if(WEBSPACE_PROTO_TESTS)
    enable_testing()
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

    add_executable(webspace_proto_tests tests/test_roundtrip.cpp tests/test_quant.cpp tests/test_messages.cpp)
    target_compile_definitions(webspace_proto_tests PRIVATE
        WEBSPACE_PROTO_TESTDATA="${CMAKE_CURRENT_SOURCE_DIR}/../testdata")
    target_link_libraries(webspace_proto_tests PRIVATE webspace::proto Catch2::Catch2WithMain)
    target_compile_features(webspace_proto_tests PRIVATE cxx_std_20)
    catch_discover_tests(webspace_proto_tests)
endif()
