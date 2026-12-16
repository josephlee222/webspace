add_executable(webspace_core_tests
    test_version.cpp
    test_url.cpp
    test_sha256.cpp
    test_manifest.cpp
    test_cache.cpp
    test_download.cpp
    test_navigator.cpp
    test_identity.cpp
    test_room_client.cpp
    test_presence.cpp
)
target_link_libraries(webspace_core_tests PRIVATE webspace_core Catch2::Catch2WithMain)
catch_discover_tests(webspace_core_tests)
