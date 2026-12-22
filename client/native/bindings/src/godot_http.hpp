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
    explicit GodotHttpTransport(int idle_timeout_ms);
    ~GodotHttpTransport() override;

    core::HttpResult fetch(const core::HttpRequest& request, core::HttpSink& sink) override;

private:
    void close_idle();  // kept-alive connections
    godot::Ref<godot::HTTPClient> borrow(const std::string& origin);
    void give_back(const std::string& origin, godot::Ref<godot::HTTPClient> c);

    std::mutex mu_;
    std::map<std::string, std::vector<godot::Ref<godot::HTTPClient>>> idle_;
    int idle_timeout_ms_;
    std::string user_agent_;
};

}  // namespace webspace
