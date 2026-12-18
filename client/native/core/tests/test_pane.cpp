#include <catch2/catch_test_macros.hpp>
#include <catch2/matchers/catch_matchers_string.hpp>

#include <string>
#include <vector>

#include "webspace/core/pane.hpp"

using namespace webspace::core;
using Catch::Matchers::ContainsSubstring;

namespace {

PaneParseResult parse(const std::string& s) {
    return parse_pane_document({reinterpret_cast<const uint8_t*>(s.data()), s.size()});
}

std::string doc(const std::string& blocks, const std::string& extra = "") {
    return R"({"format": "webspace-pane/1")" + extra + R"(, "blocks": [)" + blocks + "]}";
}

bool has_problem(const PaneParseResult& r, const std::string& part) {
    for (const auto& p : r.problems) {
        if (p.find(part) != std::string::npos) return true;
    }
    return false;
}

}  // namespace

TEST_CASE("pane document: every block kind", "[pane]") {
    const auto r = parse(doc(R"(
        {"heading": "Question {{vars.round}} of {{ vars.rounds }}"},
        {"text": "**{{data.question}}**"},
        {"image": "images/a.png"},
        {"slides": ["a.png", "{{data.pic}}"], "seconds": 4},
        {"row": [{"button": "Start", "name": "start", "value": "{{me.answer}}"}, {"spacer": 8}]},
        {"column": [{"progress": "data.done", "of": "data.total"}]},
        {"choices": "data.options", "name": "answer", "columns": 2, "selected": "me.answer", "correct": "data.correct"},
        {"countdown": "question", "seconds": 20},
        {"table": "data.top5", "columns": ["name", "score"], "titles": ["Player", "Points"]})",
                             R"(, "size": [4, 2.25], "title": "Quiz")"));
    REQUIRE(r.ok());
    CHECK(r.problems.empty());
    const PaneDocument& d = *r.document;
    CHECK(d.width == 4.0);
    CHECK(d.height == 2.25);
    CHECK(d.title == "Quiz");
    REQUIRE(d.blocks.size() == 9);
    CHECK(d.block_count == 12);  // with the row's and column's children
    CHECK(d.blocks[0].kind == PaneBlockKind::Heading);
    CHECK(d.blocks[3].items.size() == 2);
    CHECK(d.blocks[3].number == 4);
    CHECK(d.blocks[4].children[0].name == "start");
    CHECK(d.blocks[4].children[0].value == "{{me.answer}}");
    CHECK(d.blocks[5].children[0].value == "data.total");
    CHECK(d.blocks[6].number == 2);
    CHECK(d.blocks[6].correct == "data.correct");
    CHECK(d.blocks[7].text == "question");
    CHECK(d.blocks[8].items == std::vector<std::string>{"name", "score"});
    CHECK(d.blocks[8].titles == std::vector<std::string>{"Player", "Points"});
    // 4 x 2.25 m at the default 256 px/m is 1024 x 576.
    CHECK(d.texture_width() == 1024);
    CHECK(d.texture_height() == 576);
}

TEST_CASE("pane document: texture is capped at 1024 per side", "[pane]") {
    const auto r = parse(doc("", R"(, "size": [16, 4], "pixels_per_metre": 512)"));
    REQUIRE(r.ok());
    CHECK(r.document->texture_width() == 1024);
    CHECK(r.document->texture_height() == 256);
}

TEST_CASE("pane document: refused files", "[pane]") {
    CHECK(parse("not json").error == PaneError::InvalidJson);
    CHECK(parse(R"({"format": "webspace-logic/1"})").error == PaneError::NotAPane);
    CHECK(parse("[]").error == PaneError::NotAPane);
    CHECK(parse(std::string(kMaxPaneBytes + 1, ' ')).error == PaneError::TooLarge);
    std::string many;
    for (int i = 0; i < 65; ++i) many += std::string(i ? "," : "") + R"({"spacer": 1})";
    CHECK(parse(doc(many)).error == PaneError::TooMany);
    std::string deep = R"({"spacer": 1})";
    for (int i = 0; i < 5; ++i) deep = R"({"row": [)" + deep + "]}";
    CHECK(parse(doc(deep)).error == PaneError::TooMany);
    std::string text;
    for (int i = 0; i < 5; ++i) text += std::string(i ? "," : "") + R"({"text": ")" + std::string(1000, 'a') + R"("})";
    const auto big = parse(doc(text));
    CHECK(big.error == PaneError::TooMany);
    CHECK_THAT(big.message, ContainsSubstring("4096"));
}

TEST_CASE("pane document: rows and columns nest to the limit", "[pane]") {
    // kMaxPaneDepth levels hold blocks: the leaf sits on the last one, and its
    // empty child list is not a level of its own (the fuzz harness once
    // counted it as one).
    std::string deep = R"({"text": "leaf"})";
    for (int i = 1; i < kMaxPaneDepth; ++i)
        deep = std::string(i % 2 ? R"({"row": [)" : R"({"column": [)") + deep + "]}";
    const auto r = parse(doc(deep));
    REQUIRE(r.ok());
    const std::vector<PaneBlock>* level = &r.document->blocks;
    int depth = 1;
    while (!level->empty() && !(*level)[0].children.empty()) {
        level = &(*level)[0].children;
        ++depth;
    }
    CHECK(depth == kMaxPaneDepth);
    REQUIRE(level->size() == 1);
    CHECK((*level)[0].kind == PaneBlockKind::Text);
    CHECK((*level)[0].children.empty());
    CHECK(parse(doc(R"({"row": [)" + deep + "]}")).error == PaneError::TooMany);
}

TEST_CASE("pane document: bad blocks are dropped with a problem", "[pane]") {
    const auto r = parse(doc(R"(
        {"video": "a.mp4"},
        {"heading": "a", "text": "b"},
        {"image": "../secret.png"},
        {"image": "logic/questions.json"},
        {"image": "https://elsewhere.example/a.png"},
        {"image": "{{data.a}} and {{data.b}}"},
        {"button": "Go"},
        {"button": "Go", "name": "bad name"},
        {"choices": "options", "name": "answer"},
        {"table": "data.rows", "columns": []},
        {"text": "Hi {{player.name}}"},
        {"spacer": 900},
        {"heading": "kept"})"));
    REQUIRE(r.ok());
    const auto& b = r.document->blocks;
    // Kept: the text with a bad binding (it shows empty), the clamped
    // spacer and the last heading.
    REQUIRE(b.size() == 3);
    CHECK(b[0].kind == PaneBlockKind::Text);
    CHECK(b[1].number == 200);
    CHECK(b[2].text == "kept");
    CHECK(has_problem(r, "no kind this app knows"));
    CHECK(has_problem(r, "more than one kind"));
    CHECK(has_problem(r, "outside logic/"));
    CHECK(has_problem(r, "one binding"));
    CHECK(has_problem(r, "blocks[6].name"));
    CHECK(has_problem(r, "{{player.name}}"));
    CHECK(has_problem(r, "1 to 8 keys"));
}

TEST_CASE("pane document: table titles must match the columns", "[pane]") {
    const auto r = parse(doc(R"(
        {"table": "data.rows", "columns": ["place", "name"], "titles": ["#"]},
        {"table": "data.rows", "columns": ["place"], "titles": [3]})"));
    REQUIRE(r.ok());
    const auto& b = r.document->blocks;
    // Both tables stay, showing their keys.
    REQUIRE(b.size() == 2);
    CHECK(b[0].titles.empty());
    CHECK(b[1].titles.empty());
    CHECK(has_problem(r, "one heading for each column"));
    CHECK(has_problem(r, "titles[0] must be text"));
}

TEST_CASE("pane bindings", "[pane]") {
    CHECK(is_pane_binding("data.options"));
    CHECK(is_pane_binding("vars.round"));
    CHECK(is_pane_binding("state.game"));
    CHECK(is_pane_binding("me.score"));
    CHECK_FALSE(is_pane_binding("player.score"));
    CHECK_FALSE(is_pane_binding("data."));
    CHECK_FALSE(is_pane_binding("data.a.b"));
    CHECK_FALSE(is_pane_binding("data.1a"));
    CHECK(pane_template_bindings("a {{x}} b {{ y.z }} {{unclosed") == std::vector<std::string>{"x", "y.z"});
}
