#pragma once
// A fresh folder per test; random names keep parallel ctest runs apart.

#include <filesystem>
#include <random>
#include <string>

namespace webspace::test {

struct TempDir {
    std::filesystem::path path;
    TempDir() {
        std::random_device rd;
        path =
            std::filesystem::temp_directory_path() / ("webspace-test-" + std::to_string(rd()) + std::to_string(rd()));
        std::filesystem::remove_all(path);
    }
    ~TempDir() {
        std::error_code ec;
        std::filesystem::remove_all(path, ec);
    }
    TempDir(const TempDir&) = delete;
    TempDir& operator=(const TempDir&) = delete;
};

}  // namespace webspace::test
