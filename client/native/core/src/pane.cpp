#include "webspace/core/pane.hpp"

#include <yyjson.h>

#include <algorithm>
#include <cmath>
#include <memory>

namespace webspace::core {

const char* to_string(PaneError e) {
    switch (e) {
        case PaneError::None:
            return "none";
        case PaneError::TooLarge:
            return "too large";
        case PaneError::InvalidJson:
            return "invalid JSON";
        case PaneError::NotAPane:
            return "not a pane document";
        case PaneError::TooMany:
            return "too many blocks";
    }
    return "unknown";
}

const char* to_string(PaneBlockKind k) {
    switch (k) {
        case PaneBlockKind::Heading:
            return "heading";
        case PaneBlockKind::Text:
            return "text";
        case PaneBlockKind::Image:
            return "image";
        case PaneBlockKind::Slides:
            return "slides";
        case PaneBlockKind::Row:
            return "row";
        case PaneBlockKind::Column:
            return "column";
        case PaneBlockKind::Button:
            return "button";
        case PaneBlockKind::Choices:
            return "choices";
        case PaneBlockKind::Countdown:
            return "countdown";
        case PaneBlockKind::Progress:
            return "progress";
        case PaneBlockKind::Table:
            return "table";
        case PaneBlockKind::Spacer:
            return "spacer";
        case PaneBlockKind::Divider:
            return "divider";
        case PaneBlockKind::Badge:
            return "badge";
        case PaneBlockKind::Icon:
            return "icon";
        case PaneBlockKind::Each:
            return "each";
        case PaneBlockKind::Stepper:
            return "stepper";
        case PaneBlockKind::Rating:
            return "rating";
    }
    return "unknown";
}

namespace {

constexpr size_t kMaxName = 32;
constexpr size_t kMaxTitle = 80;
constexpr size_t kMaxPath = 256;
constexpr size_t kMaxValue = 64;  // the room's limit for a button value

bool is_letter(char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}
bool is_digit(char c) {
    return c >= '0' && c <= '9';
}

bool is_name(std::string_view s) {
    if (s.empty() || s.size() > kMaxName) return false;
    if (!is_letter(s[0]) && s[0] != '_') return false;
    return std::all_of(s.begin(), s.end(), [](char c) { return is_letter(c) || is_digit(c) || c == '_'; });
}

template <size_t N>
bool one_of(std::string_view s, const char* const (&list)[N]) {
    return std::any_of(std::begin(list), std::end(list), [s](const char* v) { return s == v; });
}

template <size_t N>
std::string joined(const char* const (&list)[N]) {
    std::string out;
    for (const char* v : list) out += (out.empty() ? "" : ", ") + std::string(v);
    return out;
}

// An icon name: lower-case letters, digits and '-' (the app's icon set).
bool is_icon_name(std::string_view s) {
    if (s.empty() || s.size() > kMaxPaneIconName) return false;
    return std::all_of(s.begin(), s.end(), [](char c) { return (c >= 'a' && c <= 'z') || is_digit(c) || c == '-'; });
}

struct DocFree {
    void operator()(yyjson_doc* d) const { yyjson_doc_free(d); }
};

std::string_view str_of(yyjson_val* v) {
    return {yyjson_get_str(v), yyjson_get_len(v)};
}

struct Reader {
    PaneParseResult* out;
    size_t blocks = 0;
    size_t text = 0;
    bool fatal = false;
    // Item names of the `each` blocks around the block being read.
    std::vector<std::string> locals;

    bool bound(std::string_view path) const { return is_pane_binding(path, locals); }

    void problem(std::string line) {
        if (out->problems.size() < 64) out->problems.push_back(std::move(line));
    }

    void fail(PaneError e, std::string message) {
        if (fatal) return;
        fatal = true;
        out->error = e;
        out->message = std::move(message);
    }

    // A text field: a string of at most `max` bytes whose bindings are
    // valid (a bad one is reported and kept: the app shows it empty).
    bool text_field(yyjson_val* v, const std::string& where, size_t max, std::string& dst, bool counts = true) {
        if (!yyjson_is_str(v)) {
            problem(where + " must be text");
            return false;
        }
        const std::string_view s = str_of(v);
        if (s.size() > max) {
            problem(where + " is longer than " + std::to_string(max) + " bytes");
            return false;
        }
        for (const auto& b : pane_template_bindings(s)) {
            if (!bound(b)) problem(where + ": {{" + b + "}} is not data.x, vars.x, state.x, me.x or input.x");
        }
        if (counts) {
            text += s.size();
            if (text > kMaxPaneText) fail(PaneError::TooMany, "more than 4096 bytes of text");
        }
        dst.assign(s);
        return true;
    }

    bool binding(yyjson_val* v, const std::string& where, std::string& dst) {
        if (!yyjson_is_str(v) || !bound(str_of(v))) {
            problem(where + " must be a binding such as data.options");
            return false;
        }
        dst.assign(str_of(v));
        return true;
    }

    // A condition: a binding, or "!" and one (if, enabled).
    void condition(yyjson_val* v, const std::string& where, std::string& dst) {
        if (v == nullptr) return;
        std::string_view s = yyjson_is_str(v) ? str_of(v) : std::string_view{};
        const std::string_view path = !s.empty() && s[0] == '!' ? s.substr(1) : s;
        if (!bound(path)) {
            problem(where + " must be a binding such as data.ready, or !data.ready (ignored)");
            return;
        }
        dst.assign(s);
    }

    bool name(yyjson_val* v, const std::string& where, std::string& dst) {
        if (!yyjson_is_str(v) || !is_name(str_of(v))) {
            problem(where + " must be a name (letters, digits and _)");
            return false;
        }
        dst.assign(str_of(v));
        return true;
    }

    // A file of the space (relative, not in logic/), or one binding.
    bool path(yyjson_val* v, const std::string& where, std::string& dst) {
        if (!yyjson_is_str(v)) {
            problem(where + " must be a file of the space");
            return false;
        }
        const std::string_view s = str_of(v);
        const auto binds = pane_template_bindings(s);
        if (!binds.empty()) {
            if (binds.size() != 1 || s.size() != binds[0].size() + 4 || !bound(binds[0])) {
                problem(where + " must be a file or one binding such as {{data.image}}");
                return false;
            }
            dst.assign(s);
            return true;
        }
        std::string lower(s);
        std::transform(lower.begin(), lower.end(), lower.begin(),
                       [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
        const bool bad = s.empty() || s.size() > kMaxPath || s[0] == '/' || s[0] == '\\' ||
                         lower.find("://") != std::string::npos || lower.find("..") != std::string::npos ||
                         lower.find('\\') != std::string::npos || lower.rfind("logic/", 0) == 0 ||
                         lower.rfind("logic.", 0) == 0 || lower == "logic";
        if (bad) {
            problem(where + " must be a file of the space (a relative path outside logic/)");
            return false;
        }
        dst.assign(s);
        return true;
    }

    double number(yyjson_val* v, const std::string& where, double lo, double hi, double fallback) {
        if (v == nullptr) return fallback;
        if (!yyjson_is_num(v) || !std::isfinite(yyjson_get_num(v))) {
            problem(where + " must be a number");
            return fallback;
        }
        const double n = yyjson_get_num(v);
        if (n < lo || n > hi) {
            problem(where + " must be from " + std::to_string(static_cast<int>(lo)) + " to " +
                    std::to_string(static_cast<int>(hi)));
            return std::clamp(n, lo, hi);
        }
        return n;
    }

    // One of `list`, or "" with a problem (the field is then ignored).
    template <size_t N>
    std::string word(yyjson_val* v, const std::string& where, const char* const (&list)[N]) {
        if (v == nullptr) return {};
        if (!yyjson_is_str(v) || !one_of(str_of(v), list)) {
            problem(where + " must be one of " + joined(list) + " (ignored)");
            return {};
        }
        return std::string(str_of(v));
    }

    // The layout fields every block may have (v0.3 M13.22).
    void layout(yyjson_val* o, const std::string& w, PaneBlock& b) {
        if (yyjson_val* v = yyjson_obj_get(o, "pad")) {
            std::vector<std::string> sides;
            bool ok = true;
            if (yyjson_is_str(v)) {
                sides.emplace_back(str_of(v));
            } else if (yyjson_is_arr(v) && yyjson_arr_size(v) >= 1 && yyjson_arr_size(v) <= 4) {
                yyjson_val* item = nullptr;
                yyjson_arr_iter it = yyjson_arr_iter_with(v);
                while ((item = yyjson_arr_iter_next(&it)) != nullptr) {
                    if (!yyjson_is_str(item))
                        ok = false;
                    else
                        sides.emplace_back(str_of(item));
                }
            } else {
                ok = false;
            }
            ok = ok &&
                 std::all_of(sides.begin(), sides.end(), [](const std::string& x) { return one_of(x, kPaneSteps); });
            if (ok)
                b.pad = std::move(sides);
            else
                problem(w + ".pad must be a spacing step or a list of 1 to 4 (" + joined(kPaneSteps) + ") (ignored)");
        }
        b.align = word(yyjson_obj_get(o, "align"), w + ".align", kPaneAligns);
        b.style = word(yyjson_obj_get(o, "style"), w + ".style", kPaneStyles);
        if (yyjson_val* v = yyjson_obj_get(o, "width")) {
            const double n = number(v, w + ".width", kMinPaneWidth, 1.0, 0.0);
            b.width = n;
        }
        const bool box = b.kind == PaneBlockKind::Row || b.kind == PaneBlockKind::Column;
        if (yyjson_val* v = yyjson_obj_get(o, "gap")) {
            if (box)
                b.gap = word(v, w + ".gap", kPaneSteps);
            else
                problem(w + ".gap is for rows and columns (ignored)");
        }
        if (yyjson_val* v = yyjson_obj_get(o, "valign")) {
            if (b.kind == PaneBlockKind::Row)
                b.valign = word(v, w + ".valign", kPaneVAligns);
            else
                problem(w + ".valign is for rows (ignored)");
        }
        condition(yyjson_obj_get(o, "if"), w + ".if", b.when);
        if (yyjson_val* v = yyjson_obj_get(o, "enabled")) {
            if (b.kind == PaneBlockKind::Button || b.kind == PaneBlockKind::Choices || b.kind == PaneBlockKind::Rating)
                condition(v, w + ".enabled", b.enabled);
            else
                problem(w + ".enabled is for buttons, choices and ratings (ignored)");
        }
    }

    // A stepper: its input's name, and whole min <= default <= max.
    bool stepper(yyjson_val* o, yyjson_val* main, const std::string& w, const std::string& kw, PaneBlock& b) {
        if (!name(main, kw, b.name)) return false;
        auto whole = [&](const char* key, double fallback) {
            return std::round(
                number(yyjson_obj_get(o, key), w + "." + key, kMinPaneStepper, kMaxPaneStepper, fallback));
        };
        b.low = whole("min", kDefaultPaneStepperMin);
        b.high = whole("max", std::max(b.low, kDefaultPaneStepperMax));
        if (b.high < b.low) {
            problem(w + ".max must not be less than min (max is min)");
            b.high = b.low;
        }
        b.number = whole("default", b.low);
        if (b.number < b.low || b.number > b.high) {
            problem(w + ".default must be from min to max");
            b.number = std::clamp(b.number, b.low, b.high);
        }
        return true;
    }

    void blocks_of(yyjson_val* arr, const std::string& where, int depth, std::vector<PaneBlock>& dst) {
        if (!yyjson_is_arr(arr)) {
            problem(where + " must be a list of blocks");
            return;
        }
        if (depth > kMaxPaneDepth) {
            fail(PaneError::TooMany, "rows, columns and each blocks nest deeper than 4");
            return;
        }
        size_t i = 0;
        yyjson_val* item = nullptr;
        yyjson_arr_iter it = yyjson_arr_iter_with(arr);
        while ((item = yyjson_arr_iter_next(&it)) != nullptr && !fatal) {
            const std::string w = where + "[" + std::to_string(i++) + "]";
            if (++blocks > kMaxPaneBlocks) {
                fail(PaneError::TooMany, "more than 64 blocks");
                return;
            }
            PaneBlock b;
            if (block(item, w, depth, b)) dst.push_back(std::move(b));
        }
    }

    bool block(yyjson_val* o, const std::string& w, int depth, PaneBlock& b) {
        if (!yyjson_is_obj(o)) {
            problem(w + " must be an object");
            return false;
        }
        static constexpr struct {
            const char* key;
            PaneBlockKind kind;
        } kKinds[] = {
            {"heading", PaneBlockKind::Heading},
            {"text", PaneBlockKind::Text},
            {"image", PaneBlockKind::Image},
            {"slides", PaneBlockKind::Slides},
            {"row", PaneBlockKind::Row},
            {"column", PaneBlockKind::Column},
            {"button", PaneBlockKind::Button},
            {"choices", PaneBlockKind::Choices},
            {"countdown", PaneBlockKind::Countdown},
            {"progress", PaneBlockKind::Progress},
            {"table", PaneBlockKind::Table},
            {"spacer", PaneBlockKind::Spacer},
            {"divider", PaneBlockKind::Divider},
            {"badge", PaneBlockKind::Badge},
            {"icon", PaneBlockKind::Icon},
            {"each", PaneBlockKind::Each},
            {"stepper", PaneBlockKind::Stepper},
            {"rating", PaneBlockKind::Rating},
        };
        yyjson_val* main = nullptr;
        int found = 0;
        for (const auto& k : kKinds) {
            if (yyjson_val* v = yyjson_obj_get(o, k.key)) {
                main = v;
                b.kind = k.kind;
                ++found;
            }
        }
        if (found != 1) {
            problem(w + (found == 0 ? " has no kind this app knows (dropped)" : " has more than one kind"));
            return false;
        }
        const std::string kw = w + "." + to_string(b.kind);
        layout(o, w, b);
        if (yyjson_val* v = yyjson_obj_get(o, "pin")) {
            if (depth == 1)
                b.pin = word(v, w + ".pin", kPanePins);
            else
                problem(w + ".pin is for the document's own blocks, not ones inside a row, column or each (ignored)");
        }
        switch (b.kind) {
            case PaneBlockKind::Heading:
            case PaneBlockKind::Text:
                return text_field(main, kw, kMaxPaneField, b.text);
            case PaneBlockKind::Image:
                return path(main, kw, b.text);
            case PaneBlockKind::Slides: {
                if (!yyjson_is_arr(main) || yyjson_arr_size(main) == 0 || yyjson_arr_size(main) > kMaxPaneSlides) {
                    problem(kw + " must list 1 to 16 images");
                    return false;
                }
                size_t i = 0;
                yyjson_val* item = nullptr;
                yyjson_arr_iter it = yyjson_arr_iter_with(main);
                while ((item = yyjson_arr_iter_next(&it)) != nullptr) {
                    std::string p;
                    if (path(item, kw + "[" + std::to_string(i++) + "]", p)) b.items.push_back(std::move(p));
                }
                b.number = number(yyjson_obj_get(o, "seconds"), w + ".seconds", 2, 60, 5);
                return !b.items.empty();
            }
            case PaneBlockKind::Row:
            case PaneBlockKind::Column:
                blocks_of(main, kw, depth + 1, b.children);
                return !fatal;
            case PaneBlockKind::Each: {
                if (!binding(main, kw, b.text)) return false;
                b.name = "item";
                if (yyjson_val* v = yyjson_obj_get(o, "as")) {
                    if (!name(v, w + ".as", b.name)) return false;
                    if (b.name == "data" || b.name == "vars" || b.name == "state" || b.name == "me" ||
                        b.name == "input") {
                        problem(w + ".as must not be data, vars, state, me or input");
                        return false;
                    }
                }
                locals.push_back(b.name);
                blocks_of(yyjson_obj_get(o, "blocks"), w + ".blocks", depth + 1, b.children);
                locals.pop_back();
                return !fatal;
            }
            case PaneBlockKind::Button: {
                if (!text_field(main, kw, kMaxTitle, b.text) || !name(yyjson_obj_get(o, "name"), w + ".name", b.name)) {
                    return false;
                }
                if (yyjson_val* v = yyjson_obj_get(o, "value")) {
                    if (!text_field(v, w + ".value", kMaxValue, b.value, false)) return false;
                }
                return true;
            }
            case PaneBlockKind::Choices:
                if (!binding(main, kw, b.text) || !name(yyjson_obj_get(o, "name"), w + ".name", b.name)) return false;
                b.number = std::round(number(yyjson_obj_get(o, "columns"), w + ".columns", 1, 4, 2));
                if (yyjson_val* v = yyjson_obj_get(o, "selected")) binding(v, w + ".selected", b.selected);
                if (yyjson_val* v = yyjson_obj_get(o, "correct")) binding(v, w + ".correct", b.correct);
                return true;
            case PaneBlockKind::Countdown:
                if (!name(main, kw, b.text)) return false;
                b.number = number(yyjson_obj_get(o, "seconds"), w + ".seconds", 0, 3600, 0);
                return true;
            case PaneBlockKind::Progress:
                if (!binding(main, kw, b.text)) return false;
                if (yyjson_val* v = yyjson_obj_get(o, "of")) binding(v, w + ".of", b.value);
                return true;
            case PaneBlockKind::Table: {
                if (!binding(main, kw, b.text)) return false;
                yyjson_val* cols = yyjson_obj_get(o, "columns");
                if (!yyjson_is_arr(cols) || yyjson_arr_size(cols) == 0 || yyjson_arr_size(cols) > kMaxPaneColumns) {
                    problem(w + ".columns must list 1 to 8 keys");
                    return false;
                }
                size_t i = 0;
                yyjson_val* item = nullptr;
                yyjson_arr_iter it = yyjson_arr_iter_with(cols);
                while ((item = yyjson_arr_iter_next(&it)) != nullptr) {
                    std::string k;
                    if (!name(item, w + ".columns[" + std::to_string(i++) + "]", k)) return false;
                    b.items.push_back(std::move(k));
                }
                if (yyjson_val* t = yyjson_obj_get(o, "titles")) {
                    if (!yyjson_is_arr(t) || yyjson_arr_size(t) != b.items.size()) {
                        problem(w + ".titles must list one heading for each column (dropped)");
                        return true;
                    }
                    i = 0;
                    it = yyjson_arr_iter_with(t);
                    while ((item = yyjson_arr_iter_next(&it)) != nullptr) {
                        std::string h;
                        if (!text_field(item, w + ".titles[" + std::to_string(i++) + "]", kMaxTitle, h)) {
                            b.titles.clear();
                            return true;
                        }
                        b.titles.push_back(std::move(h));
                    }
                }
                return true;
            }
            case PaneBlockKind::Spacer:
                b.number = number(main, kw, 0, 200, 16);
                return true;
            case PaneBlockKind::Divider:
                return text_field(main, kw, kMaxTitle, b.text);  // "" for a plain line
            case PaneBlockKind::Badge:
                return text_field(main, kw, kMaxTitle, b.text);
            case PaneBlockKind::Icon:
                if (!yyjson_is_str(main) || !is_icon_name(str_of(main))) {
                    problem(kw + " must be an icon name such as star");
                    return false;
                }
                b.text.assign(str_of(main));
                b.number =
                    number(yyjson_obj_get(o, "size"), w + ".size", kMinPaneIconDp, kMaxPaneIconDp, kDefaultPaneIconDp);
                return true;
            case PaneBlockKind::Stepper:
                return stepper(o, main, w, kw, b);
            case PaneBlockKind::Rating:
                if (!name(main, kw, b.name)) return false;
                b.number = std::round(
                    number(yyjson_obj_get(o, "of"), w + ".of", kMinPaneRating, kMaxPaneRating, kDefaultPaneRating));
                if (yyjson_val* v = yyjson_obj_get(o, "selected")) binding(v, w + ".selected", b.selected);
                return true;
        }
        return false;
    }
};

}  // namespace

bool is_pane_binding(std::string_view path) {
    const size_t dot = path.find('.');
    if (dot == std::string_view::npos) return false;
    const std::string_view root = path.substr(0, dot);
    if (root != "data" && root != "vars" && root != "state" && root != "me" && root != "input") return false;
    return is_name(path.substr(dot + 1));
}

bool is_pane_binding(std::string_view path, std::span<const std::string> locals) {
    if (is_pane_binding(path)) return true;
    const size_t dot = path.find('.');
    const std::string_view root = path.substr(0, dot);
    if (std::find(locals.begin(), locals.end(), root) == locals.end()) return false;
    return dot == std::string_view::npos || is_name(path.substr(dot + 1));
}

std::vector<std::string> pane_template_bindings(std::string_view text) {
    std::vector<std::string> out;
    size_t at = 0;
    while (true) {
        const size_t open = text.find("{{", at);
        if (open == std::string_view::npos) break;
        const size_t close = text.find("}}", open + 2);
        if (close == std::string_view::npos) break;
        std::string_view inner = text.substr(open + 2, close - open - 2);
        while (!inner.empty() && inner.front() == ' ') inner.remove_prefix(1);
        while (!inner.empty() && inner.back() == ' ') inner.remove_suffix(1);
        out.emplace_back(inner);
        at = close + 2;
    }
    return out;
}

int PaneDocument::texture_width() const {
    const double w = width * pixels_per_metre, h = height * pixels_per_metre;
    const double k = std::min(1.0, kMaxPaneTexture / std::max(w, h));
    return std::max(1, static_cast<int>(std::lround(w * k)));
}

int PaneDocument::texture_height() const {
    const double w = width * pixels_per_metre, h = height * pixels_per_metre;
    const double k = std::min(1.0, kMaxPaneTexture / std::max(w, h));
    return std::max(1, static_cast<int>(std::lround(h * k)));
}

PaneParseResult parse_pane_document(std::span<const uint8_t> bytes) {
    PaneParseResult out;
    if (bytes.size() > kMaxPaneBytes) {
        out.error = PaneError::TooLarge;
        out.message = "larger than 64 KB";
        return out;
    }
    yyjson_read_err err{};
    std::unique_ptr<yyjson_doc, DocFree> doc(yyjson_read_opts(
        const_cast<char*>(reinterpret_cast<const char*>(bytes.data())), bytes.size(), 0, nullptr, &err));
    if (!doc) {
        out.error = PaneError::InvalidJson;
        out.message = err.msg ? err.msg : "invalid JSON";
        return out;
    }
    yyjson_val* root = yyjson_doc_get_root(doc.get());
    yyjson_val* format = yyjson_obj_get(root, "format");
    if (!yyjson_is_obj(root) || !yyjson_is_str(format) || str_of(format) != kPaneFormat) {
        out.error = PaneError::NotAPane;
        out.message = "format is not \"webspace-pane/1\"";
        return out;
    }
    PaneDocument d;
    Reader r{&out};
    if (yyjson_val* size = yyjson_obj_get(root, "size")) {
        if (yyjson_is_arr(size) && yyjson_arr_size(size) == 2 && yyjson_is_num(yyjson_arr_get(size, 0)) &&
            yyjson_is_num(yyjson_arr_get(size, 1))) {
            d.width = r.number(yyjson_arr_get(size, 0), "size[0]", kMinPaneMetres, kMaxPaneMetres, d.width);
            d.height = r.number(yyjson_arr_get(size, 1), "size[1]", kMinPaneMetres, kMaxPaneMetres, d.height);
        } else {
            r.problem("size must be [width, height] in metres");
        }
    }
    d.pixels_per_metre = static_cast<int>(
        std::lround(r.number(yyjson_obj_get(root, "pixels_per_metre"), "pixels_per_metre", kMinPanePixelsPerMetre,
                             kMaxPanePixelsPerMetre, kDefaultPanePixelsPerMetre)));
    if (yyjson_val* t = yyjson_obj_get(root, "title")) r.text_field(t, "title", kMaxTitle, d.title);
    d.gap = r.word(yyjson_obj_get(root, "gap"), "gap", kPaneSteps);
    r.blocks_of(yyjson_obj_get(root, "blocks"), "blocks", 1, d.blocks);
    if (r.fatal) return out;
    d.block_count = r.blocks;
    out.document = std::move(d);
    return out;
}

}  // namespace webspace::core
