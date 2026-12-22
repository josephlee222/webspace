#include "godot_websocket.hpp"

#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>

#include <cstring>

#include "transports.hpp"

namespace webspace {

using godot::WebSocketPeer;

std::unique_ptr<core::WsTransport> make_ws_transport() {
    return std::make_unique<GodotWsTransport>();
}

GodotWsTransport::GodotWsTransport() = default;

GodotWsTransport::~GodotWsTransport() {
    close();
}

bool GodotWsTransport::open(const std::string& url, const std::vector<std::string>& protocols) {
    close();
    peer_.instantiate();
    // Snapshots are small; 64 KB in and out is plenty and bounds memory.
    peer_->set_inbound_buffer_size(64 * 1024);
    peer_->set_outbound_buffer_size(64 * 1024);
    peer_->set_max_queued_packets(256);
    godot::PackedStringArray offered;
    for (const auto& p : protocols) offered.push_back(godot::String::utf8(p.c_str()));
    peer_->set_supported_protocols(offered);  // the handshake fails unless the server picks one
    return peer_->connect_to_url(godot::String::utf8(url.c_str())) == godot::OK;
}

void GodotWsTransport::poll() {
    if (peer_.is_valid()) peer_->poll();
}

core::WsState GodotWsTransport::state() {
    if (peer_.is_null()) return core::WsState::Closed;
    switch (peer_->get_ready_state()) {
        case WebSocketPeer::STATE_CONNECTING:
            return core::WsState::Connecting;
        case WebSocketPeer::STATE_OPEN:
            return core::WsState::Open;
        case WebSocketPeer::STATE_CLOSING:
            return core::WsState::Closing;
        default:
            return core::WsState::Closed;
    }
}

bool GodotWsTransport::receive(std::vector<uint8_t>& frame) {
    while (peer_.is_valid() && peer_->get_available_packet_count() > 0) {
        const godot::PackedByteArray p = peer_->get_packet();
        if (peer_->was_string_packet()) continue;  // the protocol is binary only
        frame.resize(static_cast<size_t>(p.size()));
        if (!frame.empty()) std::memcpy(frame.data(), p.ptr(), frame.size());
        return true;
    }
    return false;
}

bool GodotWsTransport::send(std::span<const uint8_t> frame) {
    if (peer_.is_null() || peer_->get_ready_state() != WebSocketPeer::STATE_OPEN) return false;
    godot::PackedByteArray p;
    p.resize(static_cast<int64_t>(frame.size()));
    if (!frame.empty()) std::memcpy(p.ptrw(), frame.data(), frame.size());
    return peer_->send(p, WebSocketPeer::WRITE_MODE_BINARY) == godot::OK;
}

size_t GodotWsTransport::unsent() {
    return peer_.is_valid() ? static_cast<size_t>(peer_->get_current_outbound_buffered_amount()) : 0;
}

void GodotWsTransport::close() {
    if (peer_.is_valid()) {
        if (peer_->get_ready_state() == WebSocketPeer::STATE_OPEN) {
            peer_->close(1000, "bye");
            peer_->poll();  // flush the close frame before the peer goes away
        }
        peer_.unref();
    }
}

}  // namespace webspace
