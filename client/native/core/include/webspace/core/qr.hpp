#pragma once
// QR codes, for showing a link to a phone's camera.

#include <cstdint>
#include <string>
#include <vector>

namespace webspace::core {

struct QrCode {
    int size = 0;                  // modules a side, without the quiet zone; 0: too long
    std::vector<uint8_t> modules;  // size * size, row by row, 1 = dark
};

// `text` (UTF-8, at most a few hundred characters: past that a phone can't
// read it off a screen) with medium error correction, or more where it fits.
QrCode qr_encode(const std::string& text);

}  // namespace webspace::core
