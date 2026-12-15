#pragma once

#include <string_view>

namespace webspace::core {

struct Version {
    int major;
    int minor;
    int patch;
};

/// Client version as "major.minor.patch". Single source: project() in CMakeLists.txt.
std::string_view version() noexcept;

/// Client version as numbers, for protocol and manifest `minClient` checks.
Version version_numbers() noexcept;

}  // namespace webspace::core
