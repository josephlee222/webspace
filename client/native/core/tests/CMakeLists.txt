add_executable(webspace_core_tests
    test_version.cpp
    test_url.cpp
    test_credentials.cpp
    test_sha256.cpp
    test_manifest.cpp
    test_cache.cpp
    test_download.cpp
    test_navigator.cpp
    test_identity.cpp
    test_root_identity.cpp
    test_handover.cpp
    test_qr.cpp
    test_os_vault.cpp
    test_run_lock.cpp
    test_room_client.cpp
    test_presence.cpp
    test_glb.cpp
    test_avatar.cpp
    test_places.cpp
    test_logic.cpp
    test_pane.cpp
    test_canvas.cpp
    test_voxedit.cpp
)
target_link_libraries(webspace_core_tests PRIVATE webspace_core Catch2::Catch2WithMain)
FetchContent_GetProperties(yyjson)
FetchContent_GetProperties(meshoptimizer)
# test_glb.cpp builds meshopt-encoded fixtures and reads JSON back with the
# same third-party headers the core compiles privately.
target_include_directories(webspace_core_tests PRIVATE
    ${yyjson_SOURCE_DIR}/src
    ${meshoptimizer_SOURCE_DIR}/src
)
# Canvas mesher fixtures written by tools/gltfgen/canvas_fixtures.py.
target_compile_definitions(webspace_core_tests PRIVATE
    WEBSPACE_TESTDATA="${CMAKE_CURRENT_SOURCE_DIR}/testdata"
)
catch_discover_tests(webspace_core_tests)
