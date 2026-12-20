#pragma once
// Pane documents ("webspace-pane/1", v0.2 M11.1): what a 2D pane in a space
// shows. A document is a list of blocks (heading, Markdown text, image,
// slides, row, column, button, choices, countdown, progress, table,
// spacer, and since v0.3 divider, badge, icon, each, and since v0.3.1
// stepper) whose text may hold {{bindings}} to logic values. Every block may also carry layout fields
// (v0.3 M13.22): pad, align, width, style; rows, columns and the document
// a gap; rows a valign. The app fills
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
// Each (v0.3 M18.5): its blocks repeat for at most this many list items.
inline constexpr size_t kMaxPaneEach = 32;
// Size of the pane in the world, metres, and its texture.
inline constexpr double kMinPaneMetres = 0.25;
inline constexpr double kMaxPaneMetres = 16.0;
inline constexpr int kMinPanePixelsPerMetre = 32;
inline constexpr int kMaxPanePixelsPerMetre = 512;
inline constexpr int kDefaultPanePixelsPerMetre = 256;
inline constexpr int kMaxPaneTexture = 1024;  // per side

// Layout field values (v0.3 M13.22). Spacing steps are the app's inset
// names (UiTokens.INSETS); pad takes 1 to 4 of them in CSS order.
inline constexpr const char* kPaneSteps[] = {"none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"};
inline constexpr const char* kPaneAligns[] = {"start", "center", "end", "fill"};
inline constexpr const char* kPaneVAligns[] = {"top", "center", "bottom", "fill"};
inline constexpr const char* kPaneStyles[] = {"plain", "card", "accent", "warning"};
// v0.3.1: a document's own block with "pin": "bottom" stays under the
// scroll in the app's pane sheet (its buttons never scroll away); on the
// pane in the world it stays where it is.
inline constexpr const char* kPanePins[] = {"bottom"};
// Width: a share of the space the block is in, from 0.05 to 1.
inline constexpr double kMinPaneWidth = 0.05;
// Icon: a name from the app's icon set, and its size in dp.
inline constexpr size_t kMaxPaneIconName = 40;
inline constexpr double kMinPaneIconDp = 12, kMaxPaneIconDp = 128, kDefaultPaneIconDp = 24;
// Stepper (v0.3.1): a whole number the visitor sets with - and +, from
// min to max (both within these), starting at default. Buttons read it as
// {{input.<name>}}; it never leaves the app on its own.
inline constexpr double kMinPaneStepper = 0, kMaxPaneStepper = 999;
inline constexpr double kDefaultPaneStepperMin = 1, kDefaultPaneStepperMax = 9;
// Rating (0.4.0): 3 to 5 stars; a press sends pane.button with the
// rating's name and the stars ("1" to "5") as the value.
inline constexpr double kMinPaneRating = 3, kMaxPaneRating = 5, kDefaultPaneRating = 5;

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
    Divider,  // a line, with an optional label (v0.3)
    Badge,    // a short tinted pill
    Icon,     // an icon from the app's set
    Each,     // its children once for each item of a list binding (v0.3 M18.5)
    Stepper,  // a number the visitor sets with - and +, read as {{input.name}} (v0.3.1)
    Rating,   // 3 to 5 stars that press pane.button `name` with the stars (0.4.0)
};

const char* to_string(PaneBlockKind k);

struct PaneBlock {
    PaneBlockKind kind = PaneBlockKind::Spacer;
    // Heading/Text: the template. Button: the label template. Image: the
    // path template. Countdown: the timer's name. Choices, Table, Progress:
    // the binding path of the list or number.
    std::string text;
    // Button, Choices and Rating: the button name the room gets ("pane.button").
    // Each: the item's name in its blocks' bindings ("item": {{item.x}}).
    // Stepper: its input's name ({{input.<name>}}).
    std::string name;
    // Button: the value template. Progress: the "of" binding path, or "".
    std::string value;
    // Choices: binding paths of the visitor's pick and the right answer
    // (shown after reveal); "" when unused. Rating: the stars shown filled.
    std::string selected;
    std::string correct;
    // Slides: image paths. Table: the column keys.
    std::vector<std::string> items;
    // Table: the column headings (plain text, one per key); empty shows the
    // keys.
    std::vector<std::string> titles;
    // Row, Column, Each.
    std::vector<PaneBlock> children;
    // Spacer: dp. Countdown: the timer's full length (seconds, for the
    // ring). Slides: seconds per image. Choices: columns. Icon: size in dp.
    // Stepper: the number it starts at. Rating: how many stars.
    double number = 0;
    // Stepper: the lowest and highest number (whole, low <= number <= high).
    double low = 0;
    double high = 0;

    // Layout (every kind, v0.3 M13.22); empty or 0 when not given.
    std::vector<std::string> pad;  // 1 to 4 kPaneSteps, CSS order
    std::string align;             // kPaneAligns
    double width = 0;              // share, kMinPaneWidth to 1
    std::string style;             // kPaneStyles
    std::string gap;               // Row, Column: a kPaneSteps name
    std::string valign;            // Row: kPaneVAligns
    // v0.3 M18.5: shown only while `when` (the "if" field) is true, and a
    // Button or Choices pressable only while `enabled` is: a binding, or
    // "!" and a binding for its opposite; "" when not given.
    std::string when;
    std::string enabled;
    // v0.3.1: "bottom" or "" (kPanePins); only the document's own blocks.
    std::string pin;
};

struct PaneDocument {
    double width = 2.0;  // metres
    double height = 1.125;
    int pixels_per_metre = kDefaultPanePixelsPerMetre;
    std::string title;  // template; the sheet's title
    std::string gap;    // between top-level blocks: a kPaneSteps name, or ""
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

// A binding path: data.x, vars.x, state.x, me.x or (v0.3.1) input.x, a
// stepper's number (x a logic name).
bool is_pane_binding(std::string_view path);

// A binding inside `each` blocks: the above, or one of `locals` (each's
// item names) alone or with a field ("item", "item.crop").
bool is_pane_binding(std::string_view path, std::span<const std::string> locals);

// The {{...}} parts of a template, in order (without the braces).
std::vector<std::string> pane_template_bindings(std::string_view text);

}  // namespace webspace::core
