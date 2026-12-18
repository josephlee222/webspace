#pragma once
// Pane documents ("webspace-pane/1", v0.2 M11.1): what a 2D pane in a space
// shows. A document is a list of blocks (heading, Markdown text, image,
// slides, row, column, button, choices, countdown, progress, table,
// spacer) whose text may hold {{bindings}} to logic values. The app fills
// the bindings and draws the blocks with its UI kit; the room never sees
// the document.
//
// parse_pane_document() reads untrusted bytes from a space's server. It
// enforces the size, block, depth and text limits, checks every field it
// keeps, and drops (with a problem line) any block it does not understand,
// so a document written for a newer app still shows what this one knows.
//
//     {"format": "webspace-pane/1", "size": [4, 2.25], "title": "Question",
//      "blocks": [{"heading": "Question {{vars.round}}"},
//                 {"choices": "data.options", "name": "answer", "columns": 2}]}

#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

namespace webspace::core {

inline constexpr const char* kPaneFormat = "webspace-pane/1";
inline constexpr size_t kMaxPaneBytes = 64 * 1024;
// Blocks in one document, counting those inside rows and columns.
inline constexpr size_t kMaxPaneBlocks = 64;
// Rows and columns inside each other.
inline constexpr int kMaxPaneDepth = 4;
// One text field, and all the document's text together (the app applies
// the same total after bindings are filled).
inline constexpr size_t kMaxPaneField = 1024;
inline constexpr size_t kMaxPaneText = 4096;
inline constexpr size_t kMaxPaneChoices = 4;
inline constexpr size_t kMaxPaneColumns = 8;
inline constexpr size_t kMaxPaneSlides = 16;
// Size of the pane in the world, metres, and its texture.
inline constexpr double kMinPaneMetres = 0.25;
inline constexpr double kMaxPaneMetres = 16.0;
inline constexpr int kMinPanePixelsPerMetre = 32;
inline constexpr int kMaxPanePixelsPerMetre = 512;
inline constexpr int kDefaultPanePixelsPerMetre = 256;
inline constexpr int kMaxPaneTexture = 1024;  // per side

enum class PaneError {
    None,
    TooLarge,     // over kMaxPaneBytes
    InvalidJson,  //
    NotAPane,     // JSON, but no or another "format"
    TooMany,      // more than kMaxPaneBlocks blocks, or nested too deep
};

const char* to_string(PaneError e);

enum class PaneBlockKind {
    Heading,
    Text,       // Markdown (bold, italic, code, lists, line breaks)
    Image,      // a file of the space, or a {{binding}} naming one
    Slides,     // images shown in turn
    Row,        // children side by side
    Column,     // children stacked
    Button,     // sends pane.button `name` with `value` to the room
    Choices,    // answer buttons from a list binding
    Countdown,  // a timer's time left
    Progress,   // a bar from a number binding (0..1, or of `of`)
    Table,      // rows from a list binding
    Spacer,
};

const char* to_string(PaneBlockKind k);

struct PaneBlock {
    PaneBlockKind kind = PaneBlockKind::Spacer;
    // Heading/Text: the template. Button: the label template. Image: the
    // path template. Countdown: the timer's name. Choices, Table, Progress:
    // the binding path of the list or number.
    std::string text;
    // Button and Choices: the button name the room gets ("pane.button").
    std::string name;
    // Button: the value template. Progress: the "of" binding path, or "".
    std::string value;
    // Choices: binding paths of the visitor's pick and the right answer
    // (shown after reveal); "" when unused.
    std::string selected;
    std::string correct;
    // Slides: image paths. Table: the column keys.
    std::vector<std::string> items;
    // Table: the column headings (plain text, one per key); empty shows the
    // keys.
    std::vector<std::string> titles;
    // Row, Column.
    std::vector<PaneBlock> children;
    // Spacer: dp. Countdown: the timer's full length (seconds, for the
    // ring). Slides: seconds per image. Choices: columns.
    double number = 0;
};

struct PaneDocument {
    double width = 2.0;  // metres
    double height = 1.125;
    int pixels_per_metre = kDefaultPanePixelsPerMetre;
    std::string title;  // template; the sheet's title
    std::vector<PaneBlock> blocks;
    size_t block_count = 0;  // including nested ones

    // Texture size: size * pixels_per_metre, scaled down so neither side
    // is over kMaxPaneTexture.
    int texture_width() const;
    int texture_height() const;
};

struct PaneParseResult {
    std::optional<PaneDocument> document;
    PaneError error = PaneError::None;
    std::string message;
    // What was dropped or corrected (unknown blocks, bad bindings, ...).
    std::vector<std::string> problems;
    bool ok() const { return document.has_value(); }
};

PaneParseResult parse_pane_document(std::span<const uint8_t> bytes);

// A binding path: data.x, vars.x, state.x or me.x (x a logic name).
bool is_pane_binding(std::string_view path);

// The {{...}} parts of a template, in order (without the braces).
std::vector<std::string> pane_template_bindings(std::string_view text);

}  // namespace webspace::core
