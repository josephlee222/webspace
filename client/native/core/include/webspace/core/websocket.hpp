#pragma once
// WsTransport: the seam between RoomClient and a WebSocket implementation.
// The Godot bindings implement it with WebSocketPeer; tests with an
// in-memory fake. All calls come from one thread (the room thread).

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

namespace webspace::core {

enum class WsState { Closed, Connecting, Open, Closing };

class WsTransport {
public:
    virtual ~WsTransport() = default;
    // Starts connecting to a ws:// or wss:// URL, offering the given
    // subprotocols (Sec-WebSocket-Protocol; none when empty). When some are
    // offered the server must pick one of them. False if it cannot start.
    virtual bool open(const std::string& url, const std::vector<std::string>& protocols) = 0;
    // Moves the connection along; call before state(), receive() and send().
    virtual void poll() = 0;
    virtual WsState state() = 0;
    // Takes the next binary frame. False when none is waiting.
    virtual bool receive(std::vector<uint8_t>& frame) = 0;
    virtual bool send(std::span<const uint8_t> frame) = 0;
    // Bytes of sent frames that still wait for the network.
    virtual size_t unsent() = 0;
    virtual void close() = 0;
};

}  // namespace webspace::core
