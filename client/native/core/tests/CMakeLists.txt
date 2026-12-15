add_executable(webspace_core_tests
    test_version.cpp
)
target_link_libraries(webspace_core_tests PRIVATE webspace_core Catch2::Catch2WithMain)
catch_discover_tests(webspace_core_tests)
