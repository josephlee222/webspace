#pragma once
// HttpTransport: the one seam between core networking and the platform.
//
// Core code (Downloader, Navigator) runs on worker threads and calls fetch()
// as a blocking call. The Godot bindings implement it with HTTPClient; tests
// implement it in memory. A transport never follows redirects: callers do,
// so that every hop is checked against the origin rules.

#include <atomic>
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace webspace::core {

using HttpHeaders = std::vector<std::pair<std::string, std::string>>;

// Case-insensitive header lookup; empty when absent.
std::string_view header(const HttpHeaders& h, std::string_view name);

struct HttpRequest {
    std::string url;  // absolute, without fragment
    HttpHeaders headers;
    std::string method = "GET";  // GET, HEAD, POST or PUT
    std::string body;            // POST or PUT body (send Content-Type in headers)
    // Polled by the transport while it waits (connect, response, body), so a
    // cancelled request ends promptly. May be null.
    const std::atomic<bool>* cancel = nullptr;
};

struct HttpResponseHead {
    int status = 0;
    HttpHeaders headers;  // names as sent; use header() to read
};

// Receives a response. Return false from either call to cancel the request.
class HttpSink {
public:
    virtual ~HttpSink() = default;
    virtual bool on_head(const HttpResponseHead& head) = 0;
    virtual bool on_body(std::span<const uint8_t> data) = 0;
};

enum class HttpOutcome {
    Complete,   // the whole response was delivered
    Cancelled,  // a sink call returned false
    Network,    // DNS, connect, TLS or a dropped connection
};

struct HttpResult {
    HttpOutcome outcome = HttpOutcome::Network;
    std::string message;  // for Network: what failed
};

class HttpTransport {
public:
    virtual ~HttpTransport() = default;
    // Blocking. Thread-safe: called from several workers at once.
    virtual HttpResult fetch(const HttpRequest& request, HttpSink& sink) = 0;
};

}  // namespace webspace::core
