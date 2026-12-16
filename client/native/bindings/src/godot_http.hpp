#pragma once
// core::HttpTransport on top of Godot's HTTPClient (TLS via Godot's mbedTLS,
// so it behaves the same on Windows, Android and iOS).
//
// fetch() runs on Downloader worker threads. Each call borrows a kept-alive
// connection for the origin, or opens one, and returns it afterwards.

#include <godot_cpp/classes/http_client.hpp>

#include <map>
#include <mutex>
#include <string>
#include <vector>

#include "webspace/core/http.hpp"

namespace webspace {

class GodotHttpTransport : public core::HttpTransport {
public:
    GodotHttpTransport();
    ~GodotHttpTransport() override;

    core::HttpResult fetch(const core::HttpRequest& request, core::HttpSink& sink) override;

    // Gives up when no bytes move for this long.
    void set_idle_timeout_ms(int ms) { idle_timeout_ms_ = ms; }
    // Closes kept-alive connections (e.g. when the app goes to background).
    void close_idle();

private:
    godot::Ref<godot::HTTPClient> borrow(const std::string& origin);
    void give_back(const std::string& origin, godot::Ref<godot::HTTPClient> c);

    std::mutex mu_;
    std::map<std::string, std::vector<godot::Ref<godot::HTTPClient>>> idle_;
    int idle_timeout_ms_ = 30000;
    std::string user_agent_;
};

}  // namespace webspace
