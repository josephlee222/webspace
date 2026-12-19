#pragma once
// Session: the identity challenge that gets a room token (docs/realtime.md).
//
//   POST <session>         {"space", "key"}            -> {"nonce"}
//   POST <session>/verify  {"nonce", "signature", ...}  -> {"token", "room", "avatars"?, "room_auth"?, "saves"?}
//
// The token then opens the room socket. wsd 0.2 answers
// "room_auth":"subprotocol" and takes it in the Sec-WebSocket-Protocol
// header, which keeps it out of proxy and access logs; older servers only
// read it from the address (?token=). room_socket() picks the way.
//
// Blocking; runs on the room thread through HttpTransport.

#include <atomic>
#include <string>
#include <vector>

#include "webspace/core/http.hpp"
#include "webspace/core/identity.hpp"

namespace webspace::core {

enum class SessionStatus {
    Ok,
    Network,           // could not reach the server; retry later
    PasswordRequired,  // ask the user, then try again with a password
    WrongPassword,
    Refused,    // banned, not on the allowlist, no such space: do not retry
    BadAnswer,  // the server answered something unexpected; retry later
};

// The room socket's subprotocol, and the prefix of the one that carries
// the token (must match wsd's rt.Subprotocol and rt.TokenProtocol).
inline constexpr const char* kRoomProtocol = "webspace";
inline constexpr const char* kTokenProtocolPrefix = "webspace.token.";

struct SessionResult {
    SessionStatus status = SessionStatus::Network;
    std::string token;
    std::string room_url;  // ws:// or wss:// address of the room socket
    // Where this server shares avatars ("https://host/api/avatars/"), or
    // empty when it does not. Always on the session URL's origin.
    std::string avatars_url;
    // The server takes the token as a subprotocol ("room_auth":"subprotocol").
    bool token_in_protocol = false;
    // The space keeps data for each visitor ("saves": true, v0.3 M15.14):
    // the app nudges a backup of the identity once.
    bool saves = false;
    std::string message;  // for anything but Ok: what went wrong
};

// Where and how to open the room socket for an Ok session.
struct RoomSocket {
    std::string url;
    std::vector<std::string> protocols;
};
RoomSocket room_socket(const SessionResult& session);

// Errors map to statuses: password_required, wrong_password and
// too_many_tries (password lock-out; the message says how long) ask the
// user; banned, not_allowed, no_space and bad_request are final; "busy"
// (HTTP 429), 5xx and network trouble are retried with backoff.
//
// session_url: the manifest's realtime.session resolved to an absolute
// http(s) URL. space_path: the space's path on that server ("/plaza").
SessionResult request_session(HttpTransport& http, const std::string& session_url, const std::string& space_path,
                              const Identity& identity, const std::string& password,
                              const std::atomic<bool>* cancel = nullptr);

// The bytes the client signs: must match wsd's auth.SignedMessage.
std::string session_message(const std::string& host, const std::string& space_path, const std::string& nonce);

}  // namespace webspace::core
