configure_file(
    ${CMAKE_CURRENT_SOURCE_DIR}/src/version_info.hpp.in
    ${CMAKE_CURRENT_BINARY_DIR}/generated/webspace/core/version_info.hpp
    @ONLY
)

add_library(webspace_core STATIC
    src/version.cpp
)
target_include_directories(webspace_core
    PUBLIC
        ${CMAKE_CURRENT_SOURCE_DIR}/include
    PRIVATE
        ${CMAKE_CURRENT_BINARY_DIR}/generated
)
target_compile_features(webspace_core PUBLIC cxx_std_20)

if(MSVC)
    target_compile_options(webspace_core PRIVATE /W4 /permissive-)
else()
    target_compile_options(webspace_core PRIVATE -Wall -Wextra -Wpedantic)
endif()
