#include <catch2/catch_test_macros.hpp>
#include <catch2/matchers/catch_matchers_string.hpp>

#include <string>
#include <vector>

#include "webspace/core/pane.hpp"
#include "webspace/proto/contract_generated.h"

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
    CHECK(parse(std::string(webspace::contract::kMaxPaneBytes + 1, ' ')).error == PaneError::TooLarge);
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
    // webspace::contract::kMaxPaneDepth levels hold blocks: the leaf sits on the last one, and its
    // empty child list is not a level of its own (the fuzz harness once
    // counted it as one).
    std::string deep = R"({"text": "leaf"})";
    for (int i = 1; i < webspace::contract::kMaxPaneDepth; ++i)
        deep = std::string(i % 2 ? R"({"row": [)" : R"({"column": [)") + deep + "]}";
    const auto r = parse(doc(deep));
    REQUIRE(r.ok());
    const std::vector<PaneBlock>* level = &r.document->blocks;
    int depth = 1;
    while (!level->empty() && !(*level)[0].children.empty()) {
        level = &(*level)[0].children;
        ++depth;
    }
    CHECK(depth == webspace::contract::kMaxPaneDepth);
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

TEST_CASE("pane document: layout fields", "[pane]") {
    const auto r = parse(doc(R"(
        {"heading": "Board", "pad": "md", "align": "center", "style": "card"},
        {"row": [{"text": "Left", "width": 0.6}, {"text": "Right", "width": 0.4, "align": "end"}],
         "gap": "lg", "valign": "center", "pad": ["sm", "lg"]},
        {"column": [{"badge": "New", "style": "accent"}], "gap": "none", "style": "warning"},
        {"divider": ""},
        {"divider": "Scores"},
        {"icon": "star", "size": 32, "align": "center"},
        {"icon": "leaf"})",
                             R"(, "gap": "xl")"));
    REQUIRE(r.ok());
    CHECK(r.problems.empty());
    const PaneDocument& d = *r.document;
    CHECK(d.gap == "xl");
    REQUIRE(d.blocks.size() == 7);
    CHECK(d.blocks[0].pad == std::vector<std::string>{"md"});
    CHECK(d.blocks[0].align == "center");
    CHECK(d.blocks[0].style == "card");
    CHECK(d.blocks[1].gap == "lg");
    CHECK(d.blocks[1].valign == "center");
    CHECK(d.blocks[1].pad == std::vector<std::string>{"sm", "lg"});
    CHECK(d.blocks[1].children[0].width == 0.6);
    CHECK(d.blocks[1].children[1].align == "end");
    CHECK(d.blocks[2].gap == "none");
    CHECK(d.blocks[2].style == "warning");
    CHECK(d.blocks[2].children[0].kind == PaneBlockKind::Badge);
    CHECK(d.blocks[2].children[0].style == "accent");
    CHECK(d.blocks[3].kind == PaneBlockKind::Divider);
    CHECK(d.blocks[3].text.empty());
    CHECK(d.blocks[4].text == "Scores");
    CHECK(d.blocks[5].kind == PaneBlockKind::Icon);
    CHECK(d.blocks[5].text == "star");
    CHECK(d.blocks[5].number == 32);
    CHECK(d.blocks[6].number == webspace::contract::kDefaultPaneIcon);
    CHECK(std::string(to_string(PaneBlockKind::Divider)) == "divider");
}

TEST_CASE("pane document: wrong layout values are reported and ignored", "[pane]") {
    const auto r = parse(doc(R"(
        {"text": "a", "pad": "huge"},
        {"text": "b", "pad": ["sm", "md", "lg", "xl", "xxl"]},
        {"text": "c", "align": "middle", "style": "loud"},
        {"text": "d", "width": 2},
        {"text": "e", "gap": "sm", "valign": "top"},
        {"column": [], "valign": "top"},
        {"icon": "Star!"},
        {"icon": "star", "size": 500})",
                             R"(, "gap": "big")"));
    REQUIRE(r.ok());
    const PaneDocument& d = *r.document;
    CHECK(d.gap.empty());
    CHECK(has_problem(r, "blocks[0].pad must be a spacing step"));
    CHECK(d.blocks[0].pad.empty());
    CHECK(has_problem(r, "blocks[1].pad"));
    CHECK(d.blocks[1].pad.empty());
    CHECK(has_problem(r, "blocks[2].align must be one of start, center, end, fill"));
    CHECK(has_problem(r, "blocks[2].style"));
    CHECK(d.blocks[2].align.empty());
    CHECK(has_problem(r, "blocks[3].width"));
    CHECK(d.blocks[3].width == 1.0);
    CHECK(has_problem(r, "blocks[4].gap is for rows and columns"));
    CHECK(has_problem(r, "blocks[4].valign is for rows"));
    CHECK(has_problem(r, "blocks[5].valign is for rows"));
    CHECK(has_problem(r, "blocks[6].icon must be an icon name"));
    CHECK(d.blocks.size() == 7);  // the bad icon is dropped
    CHECK(has_problem(r, "blocks[7].size"));
    CHECK(d.blocks[6].number == webspace::contract::kMaxPaneIcon);
    CHECK(has_problem(r, "gap must be one of"));
}

TEST_CASE("pane document: pin keeps a document's own block under the scroll", "[pane]") {
    const auto r = parse(doc(R"(
        {"text": "Pick one"},
        {"row": [{"button": "Back", "name": "back", "pin": "bottom"}], "pin": "bottom"},
        {"button": "Bye", "name": "bye", "pin": "top"})"));
    REQUIRE(r.ok());
    const PaneDocument& d = *r.document;
    REQUIRE(d.blocks.size() == 3);
    CHECK(d.blocks[0].pin.empty());
    CHECK(d.blocks[1].pin == "bottom");
    CHECK(d.blocks[1].children[0].pin.empty());
    CHECK(has_problem(r, "blocks[1].row[0].pin is for the document's own blocks"));
    CHECK(has_problem(r, "blocks[2].pin must be one of bottom"));
    CHECK(d.blocks[2].pin.empty());
}

TEST_CASE("pane document: a stepper holds a number buttons read as input", "[pane]") {
    const auto r = parse(doc(R"(
        {"row": [{"stepper": "carrot", "min": 1, "max": 9},
                 {"button": "Buy {{input.carrot}}", "name": "buy_carrot", "value": "{{input.carrot}}",
                  "enabled": "input.carrot"}]},
        {"stepper": "few", "min": 5, "max": 2, "default": 7},
        {"stepper": "far", "max": 5000, "default": 2.6},
        {"stepper": "bad name"},
        {"each": "data.x", "as": "input", "blocks": []})"));
    REQUIRE(r.ok());
    const PaneDocument& d = *r.document;
    REQUIRE(d.blocks.size() == 3);  // the bad name and the each named input are dropped
    const PaneBlock& s = d.blocks[0].children[0];
    CHECK(s.kind == PaneBlockKind::Stepper);
    CHECK(s.name == "carrot");
    CHECK(s.low == 1);
    CHECK(s.high == 9);
    CHECK(s.number == 1);  // default: min
    CHECK(d.blocks[0].children[1].value == "{{input.carrot}}");
    CHECK(d.blocks[0].children[1].enabled == "input.carrot");
    CHECK(has_problem(r, "blocks[1].max must not be less than min"));
    CHECK(d.blocks[1].high == 5);
    CHECK(has_problem(r, "blocks[1].default must be from min to max"));
    CHECK(d.blocks[1].number == 5);
    CHECK(has_problem(r, "blocks[2].max must be from 0 to 999"));
    CHECK(d.blocks[2].high == webspace::contract::kMaxPaneStepper);
    CHECK(d.blocks[2].number == 3);  // whole numbers
    CHECK(has_problem(r, "blocks[3].stepper must be a name"));
    CHECK(has_problem(r, "blocks[4].as must not be data, vars, state, me or input"));
    CHECK(std::string(to_string(PaneBlockKind::Stepper)) == "stepper");
    CHECK(is_pane_binding("input.carrot"));
    CHECK_FALSE(is_pane_binding("input"));
}

TEST_CASE("pane document: each, if and enabled", "[pane]") {
    const auto r = parse(doc(R"(
        {"heading": "Seeds", "if": "data.open"},
        {"each": "data.seeds", "as": "seed", "blocks": [
            {"row": [{"text": "**{{seed.name}}** {{seed.price}} coins"},
                     {"button": "Buy", "name": "buy", "value": "{{seed.id}}", "enabled": "seed.affordable"}]},
            {"badge": "{{seed}}", "if": "!seed.hidden"}]},
        {"each": "me.plots", "blocks": [{"text": "{{item.crop}}"}]},
        {"choices": "data.options", "name": "pick", "enabled": "!data.locked"})"));
    REQUIRE(r.ok());
    CHECK(r.problems.empty());
    const PaneDocument& d = *r.document;
    REQUIRE(d.blocks.size() == 4);
    CHECK(d.blocks[0].when == "data.open");
    const PaneBlock& each = d.blocks[1];
    CHECK(each.kind == PaneBlockKind::Each);
    CHECK(each.text == "data.seeds");
    CHECK(each.name == "seed");
    REQUIRE(each.children.size() == 2);
    CHECK(each.children[0].children[1].enabled == "seed.affordable");
    CHECK(each.children[1].when == "!seed.hidden");
    CHECK(d.blocks[2].name == "item");
    CHECK(d.blocks[3].enabled == "!data.locked");
    CHECK(std::string(to_string(PaneBlockKind::Each)) == "each");
    CHECK(d.block_count == 9);
}

TEST_CASE("pane document: item names only bind inside their each", "[pane]") {
    const auto r = parse(doc(R"(
        {"each": "data.seeds", "blocks": [{"text": "{{item.name}}"}]},
        {"text": "{{item.name}}"},
        {"text": "x", "if": "item.ready"},
        {"text": "y", "enabled": "data.ok"},
        {"each": "data.seeds", "as": "vars", "blocks": []},
        {"each": "seeds", "blocks": []})"));
    REQUIRE(r.ok());
    CHECK_FALSE(has_problem(r, "blocks[0]"));
    CHECK(has_problem(r, "blocks[1].text: {{item.name}} is not"));
    CHECK(has_problem(r, "blocks[2].if must be a binding"));
    CHECK(r.document->blocks[2].when.empty());
    CHECK(has_problem(r, "blocks[3].enabled is for buttons, choices and ratings"));
    CHECK(has_problem(r, "blocks[4].as must not be data, vars, state, me or input"));
    CHECK(has_problem(r, "blocks[5].each must be a binding"));
    const std::vector<std::string> locals{"seed"};
    CHECK(is_pane_binding("seed", locals));
    CHECK(is_pane_binding("seed.price", locals));
    CHECK_FALSE(is_pane_binding("seed.a.b", locals));
    CHECK_FALSE(is_pane_binding("item.price", locals));
}

TEST_CASE("pane document: a rating is 3 to 5 stars that press a pane button", "[pane]") {
    const auto r = parse(doc(R"(
        {"rating": "vote", "of": 4, "selected": "me.my_vote", "enabled": "!me.voted"},
        {"rating": "stars"},
        {"rating": "many", "of": 9},
        {"rating": "bad name"})"));
    REQUIRE(r.ok());
    const PaneDocument& d = *r.document;
    REQUIRE(d.blocks.size() == 3);  // the bad name is dropped
    CHECK(d.blocks[0].kind == PaneBlockKind::Rating);
    CHECK(d.blocks[0].name == "vote");
    CHECK(d.blocks[0].number == 4);
    CHECK(d.blocks[0].selected == "me.my_vote");
    CHECK(d.blocks[0].enabled == "!me.voted");
    CHECK(d.blocks[1].number == webspace::contract::kDefaultPaneRating);
    CHECK(has_problem(r, "blocks[2].of must be from 3 to 5"));
    CHECK(d.blocks[2].number == webspace::contract::kMaxPaneRating);
    CHECK(has_problem(r, "blocks[3].rating must be a name"));
    CHECK(std::string(to_string(PaneBlockKind::Rating)) == "rating");
}
