# libFuzzer targets (clang only). Each links webspace_core built with the same
# sanitizers, set by the top-level WEBSPACE_FUZZ option.
add_executable(fuzz_manifest fuzz_manifest.cpp)
target_link_libraries(fuzz_manifest PRIVATE webspace_core)
target_link_options(fuzz_manifest PRIVATE -fsanitize=fuzzer,address,undefined)
target_compile_options(fuzz_manifest PRIVATE -fsanitize=fuzzer,address,undefined)

add_executable(fuzz_html fuzz_html.cpp)
target_link_libraries(fuzz_html PRIVATE webspace_core)
target_link_options(fuzz_html PRIVATE -fsanitize=fuzzer,address,undefined)
target_compile_options(fuzz_html PRIVATE -fsanitize=fuzzer,address,undefined)

add_executable(fuzz_glb fuzz_glb.cpp)
target_link_libraries(fuzz_glb PRIVATE webspace_core)
target_link_options(fuzz_glb PRIVATE -fsanitize=fuzzer,address,undefined)
target_compile_options(fuzz_glb PRIVATE -fsanitize=fuzzer,address,undefined)

add_executable(fuzz_logic fuzz_logic.cpp)
target_link_libraries(fuzz_logic PRIVATE webspace_core)
target_link_options(fuzz_logic PRIVATE -fsanitize=fuzzer,address,undefined)
target_compile_options(fuzz_logic PRIVATE -fsanitize=fuzzer,address,undefined)

add_executable(fuzz_pane fuzz_pane.cpp)
target_link_libraries(fuzz_pane PRIVATE webspace_core)
target_link_options(fuzz_pane PRIVATE -fsanitize=fuzzer,address,undefined)
target_compile_options(fuzz_pane PRIVATE -fsanitize=fuzzer,address,undefined)
