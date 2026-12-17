#pragma once
// Session: the identity challenge that gets a room token (docs/realtime.md).
//
//   POST <session>         {"space", "key"}            -> {"nonce"}
//   POST <session>/verify  {"nonce", "signature", ...}  -> {"token", "room", "avatars"?}
//
// Blocking; runs on the room thread through HttpTransport.

#include <atomic>
#include <string>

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

struct SessionResult {
    SessionStatus status = SessionStatus::Network;
    std::string token;
    std::string room_url;  // ws:// or wss:// address of the room socket
    // Where this server shares avatars ("https://host/api/avatars/"), or
    // empty when it does not. Always on the session URL's origin.
    std::string avatars_url;
    std::string message;  // for anything but Ok: what went wrong
};

// session_url: the manifest's realtime.session resolved to an absolute
// http(s) URL. space_path: the space's path on that server ("/plaza").
SessionResult request_session(HttpTransport& http, const std::string& session_url, const std::string& space_path,
                              const Identity& identity, const std::string& password,
                              const std::atomic<bool>* cancel = nullptr);

// The bytes the client signs: must match wsd's auth.SignedMessage.
std::string session_message(const std::string& host, const std::string& space_path, const std::string& nonce);

}  // namespace webspace::core
