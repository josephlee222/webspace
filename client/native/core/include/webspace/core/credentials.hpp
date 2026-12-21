#pragma once
// Credentials: an Authorization value the app adds to its own requests under
// one address (0.4.0 M23-D). A creator's draft at https://host/path~draft is
// served only to the space's editors, so while one is open their app sends
// "Bearer <creator token>" with every download under that path: the
// manifest, the scene, panes, logic, pictures. Nothing else on that server,
// and nothing on any other origin, sees the token.
//
// Set and cleared from the main thread; read by transports on workers.

#include <string>

#include "webspace/core/url.hpp"

namespace webspace::core::credentials {

// Sends `authorization` to `origin` ("https://host" or "http://host:port")
// for `path` and everything under it ("/a~draft" covers "/a~draft/x.glb",
// never "/a~drafts"). A second set for the same place replaces the first.
void set(const std::string& origin, const std::string& path, const std::string& authorization);

// Forgets one (an empty path forgets every one of `origin`).
void clear(const std::string& origin, const std::string& path);

void clear_all();

// The value for a request to `url`, or "" (the longest matching path wins).
std::string for_url(const Url& url);

}  // namespace webspace::core::credentials
