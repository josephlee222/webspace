#include "webspace/core/version.hpp"

#include "webspace/core/version_info.hpp"

namespace webspace::core {

std::string_view version() noexcept {
    return WEBSPACE_VERSION_STRING;
}

Version version_numbers() noexcept {
    return {WEBSPACE_VERSION_MAJOR, WEBSPACE_VERSION_MINOR, WEBSPACE_VERSION_PATCH};
}

}  // namespace webspace::core
