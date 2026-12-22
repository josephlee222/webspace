#pragma once
// core::WsTransport on Godot's WebSocketPeer (TLS through Godot's mbedTLS,
// so it behaves the same on Windows, Android and iOS). Used from the room
// thread only.

#include <godot_cpp/classes/web_socket_peer.hpp>

#include "webspace/core/websocket.hpp"

namespace webspace {

class GodotWsTransport : public core::WsTransport {
public:
    GodotWsTransport();
    ~GodotWsTransport() override;

    bool open(const std::string& url, const std::vector<std::string>& protocols) override;
    void poll() override;
    core::WsState state() override;
    bool receive(std::vector<uint8_t>& frame) override;
    bool send(std::span<const uint8_t> frame) override;
    size_t unsent() override;
    void close() override;

private:
    godot::Ref<godot::WebSocketPeer> peer_;
};

}  // namespace webspace
