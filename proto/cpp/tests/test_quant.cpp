#include <catch2/catch_test_macros.hpp>

#include <cmath>
#include <fstream>
#include <map>
#include <random>
#include <regex>
#include <sstream>
#include <string>
#include <vector>

#include "webspace/proto/quant.hpp"

namespace q = webspace::proto::quant;

namespace {

// Each object in one top-level array of quant_vectors.json as key -> numbers.
// The file is written by server/proto/cmd/quantvectors, so a small regex reader
// is enough here.
std::vector<std::map<std::string, std::vector<double>>> section(const std::string& name) {
    std::ifstream f(WEBSPACE_PROTO_TESTDATA "/quant_vectors.json");
    std::stringstream ss;
    ss << f.rdbuf();
    const std::string text = ss.str();
    const auto start = text.find("\"" + name + "\"");
    REQUIRE(start != std::string::npos);
    const auto open = text.find('[', start);
    int depth = 0;
    std::size_t end = open;
    for (; end < text.size(); ++end) {
        if (text[end] == '[') ++depth;
        if (text[end] == ']' && --depth == 0) break;
    }
    const std::string body = text.substr(open + 1, end - open - 1);
    std::vector<std::map<std::string, std::vector<double>>> out;
    const std::regex obj(R"(\{[^{}]*\})");
    const std::regex field(R"re("(\w+)"\s*:\s*(\[[^\]]*\]|[-0-9.eE+]+))re");
    const std::regex num(R"([-0-9.eE+]+)");
    for (auto it = std::sregex_iterator(body.begin(), body.end(), obj); it != std::sregex_iterator(); ++it) {
        std::map<std::string, std::vector<double>> m;
        const std::string o = it->str();
        for (auto f2 = std::sregex_iterator(o.begin(), o.end(), field); f2 != std::sregex_iterator(); ++f2) {
            const std::string v = (*f2)[2];
            for (auto n = std::sregex_iterator(v.begin(), v.end(), num); n != std::sregex_iterator(); ++n) {
                m[(*f2)[1]].push_back(std::stod(n->str()));
            }
        }
        out.push_back(std::move(m));
    }
    return out;
}

}  // namespace

TEST_CASE("quantisation matches the Go vectors", "[quant]") {
    const auto pos = section("pos");
    REQUIRE(pos.size() > 5);
    for (const auto& c : pos) {
        INFO("pos " << c.at("v")[0]);
        CHECK(q::quantize_axis(c.at("v")[0], c.at("lo")[0], c.at("hi")[0]) == c.at("want")[0]);
    }
    const auto rot = section("rot");
    REQUIRE(rot.size() > 5);
    for (const auto& c : rot) {
        const auto& v = c.at("q");
        INFO("rot " << v[0] << " " << v[1] << " " << v[2] << " " << v[3]);
        CHECK(q::quantize_rot({v[0], v[1], v[2], v[3]}) == static_cast<std::uint32_t>(c.at("want")[0]));
    }
    const auto vel = section("vel");
    REQUIRE(vel.size() > 3);
    for (const auto& c : vel) {
        INFO("vel " << c.at("v")[0]);
        CHECK(q::quantize_vel(c.at("v")[0]) == c.at("want")[0]);
    }
}

TEST_CASE("position and rotation errors stay within one step", "[quant]") {
    const q::Bounds b{{-50, -10, -50}, {50, 40, 50}};
    std::mt19937_64 rng(7);
    std::uniform_real_distribution<double> u(0, 1);
    std::normal_distribution<double> g;
    double worst_pos = 0, worst_deg = 0;
    for (int i = 0; i < 10000; ++i) {
        const std::array<double, 3> p{u(rng) * 100 - 50, u(rng) * 50 - 10, u(rng) * 100 - 50};
        const auto back = q::dequantize_pos(q::quantize_pos(p, b), b);
        for (int a = 0; a < 3; ++a) worst_pos = std::max(worst_pos, std::fabs(back[a] - p[a]));
        std::array<double, 4> r{g(rng), g(rng), g(rng), g(rng)};
        const double n = std::sqrt(r[0] * r[0] + r[1] * r[1] + r[2] * r[2] + r[3] * r[3]);
        for (auto& c : r) c /= n;
        const auto rb = q::dequantize_rot(q::quantize_rot(r));
        const double dot = std::fabs(r[0] * rb[0] + r[1] * rb[1] + r[2] * rb[2] + r[3] * rb[3]);
        worst_deg = std::max(worst_deg, 2 * std::acos(std::min(1.0, dot)) * 180 / 3.141592653589793);
    }
    CHECK(worst_pos <= 100.0 / q::kPosMax / 2 + 1e-12);
    CHECK(worst_deg < 0.25);
    const auto id = q::dequantize_rot(q::quantize_rot({0, 0, 0, 1}));
    CHECK(id == std::array<double, 4>{0, 0, 0, 1});
}
