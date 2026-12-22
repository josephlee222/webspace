#pragma once
// The network transports of the platform the app was built for: Godot's own
// clients on computers and phones, the browser's in the web build (a page
// has no sockets, and Godot's web clients only move on the page's main
// thread, while ours are used from workers).

#include <memory>

#include "webspace/core/http.hpp"
#include "webspace/core/websocket.hpp"

namespace webspace {

// idle_timeout_ms: a request gives up when no bytes move for this long.
std::unique_ptr<core::HttpTransport> make_http_transport(int idle_timeout_ms = 30000);
std::unique_ptr<core::WsTransport> make_ws_transport();

}  // namespace webspace
