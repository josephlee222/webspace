#include "webspace/core/session.hpp"

#include <yyjson.h>

#include <span>
#include <string_view>

#include "webspace/core/url.hpp"

namespace webspace::core {
namespace {

// Collects a small JSON answer (sessions answer well under 4 KB).
class BodySink : public HttpSink {
public:
    int status = 0;
    std::string body;
    bool on_head(const HttpResponseHead& head) override {
        status = head.status;
        return true;
    }
    bool on_body(std::span<const uint8_t> data) override {
        if (body.size() + data.size() > 16 * 1024) return false;
        body.append(reinterpret_cast<const char*>(data.data()), data.size());
        return true;
    }
};

std::string json_escape(std::string_view s) {
    std::string out;
    out.reserve(s.size() + 2);
    out += '"';
    for (const char c : s) {
        switch (c) {
            case '"':
                out += "\\\"";
                break;
            case '\\':
                out += "\\\\";
                break;
            case '\n':
                out += "\\n";
                break;
            case '\r':
                out += "\\r";
                break;
            case '\t':
                out += "\\t";
                break;
            default:
                if (static_cast<unsigned char>(c) < 0x20) {
                    static constexpr char hex[] = "0123456789abcdef";
                    out += "\\u00";
                    out += hex[(c >> 4) & 0xF];
                    out += hex[c & 0xF];
                } else {
                    out += c;
                }
        }
    }
    out += '"';
    return out;
}

struct Answer {
    int status = 0;
    yyjson_doc* doc = nullptr;
    ~Answer() {
        if (doc) yyjson_doc_free(doc);
    }
    std::string str(const char* key) const {
        yyjson_val* v = doc ? yyjson_obj_get(yyjson_doc_get_root(doc), key) : nullptr;
        return yyjson_is_str(v) ? std::string(yyjson_get_str(v), yyjson_get_len(v)) : std::string();
    }
    bool flag(const char* key) const {
        yyjson_val* v = doc ? yyjson_obj_get(yyjson_doc_get_root(doc), key) : nullptr;
        return yyjson_is_true(v);
    }
};

bool post(HttpTransport& http, const std::string& url, std::string body, const std::atomic<bool>* cancel, Answer& out,
          std::string& error) {
    HttpRequest req;
    req.url = url;
    req.method = "POST";
    req.body = std::move(body);
    req.headers = {{"Content-Type", "application/json"}, {"Accept", "application/json"}};
    req.cancel = cancel;
    BodySink sink;
    const HttpResult r = http.fetch(req, sink);
    if (r.outcome != HttpOutcome::Complete) {
        error = r.message.empty() ? "request cancelled" : r.message;
        return false;
    }
    out.status = sink.status;
    out.doc = yyjson_read(sink.body.data(), sink.body.size(), 0);
    return true;
}

SessionResult refused(const Answer& a, const std::string& fallback) {
    SessionResult r;
    const std::string code = a.str("error");
    r.message = a.str("message");
    if (r.message.empty()) r.message = fallback;
    if (code == "password_required") {
        r.status = SessionStatus::PasswordRequired;
    } else if (code == "wrong_password" || code == "too_many_tries") {
        r.status = SessionStatus::WrongPassword;
    } else if (code == "not_allowed" || code == "banned" || code == "no_space" || code == "bad_request") {
        r.status = SessionStatus::Refused;
    } else {
        // 429 "busy": this address asked for too many sessions; wait.
        r.status = a.status >= 500 || a.status == 429 ? SessionStatus::Network : SessionStatus::BadAnswer;
    }
    return r;
}

}  // namespace

std::string session_message(const std::string& host, const std::string& space_path, const std::string& nonce) {
    return "webspace-session-v1\n" + host + "\n" + space_path + "\n" + nonce;
}

SessionResult request_session(HttpTransport& http, const std::string& session_url, const std::string& space_path,
                              const Identity& identity, const std::string& password, const std::atomic<bool>* cancel) {
    SessionResult res;
    const auto url = Url::parse(session_url);
    if (!url || (url->scheme() != "http" && url->scheme() != "https")) {
        res.status = SessionStatus::Refused;
        res.message = "bad session address " + session_url;
        return res;
    }
    // The Host header the transport sends (what wsd sees as r.Host): the
    // origin without its scheme, so the port only when it is not the default.
    const std::string origin = url->origin();
    const std::string host = origin.substr(url->scheme().size() + 3);

    Answer ch;
    std::string err;
    if (!post(http, session_url,
              "{\"space\":" + json_escape(space_path) + ",\"key\":" + json_escape(identity.public_key_text()) + "}",
              cancel, ch, err)) {
        res.message = err;
        return res;
    }
    const std::string nonce = ch.str("nonce");
    if (ch.status != 200 || nonce.empty()) return refused(ch, "session refused");

    const auto sig = identity.sign(session_message(host, space_path, nonce));
    std::string body = "{\"nonce\":" + json_escape(nonce) + ",\"signature\":" + json_escape(base64url_encode(sig));
    if (!password.empty()) body += ",\"password\":" + json_escape(password);
    body += "}";
    Answer v;
    if (!post(http, session_url + "/verify", std::move(body), cancel, v, err)) {
        res.message = err;
        return res;
    }
    res.token = v.str("token");
    res.room_url = v.str("room");
    if (v.status != 200 || res.token.empty() || res.room_url.empty()) return refused(v, "session refused");
    // Shared avatars (M9.8): only on the session's own origin, which is
    // where the token is good, so it never goes to another server.
    if (const std::string avatars = v.str("avatars"); !avatars.empty()) {
        const auto a = url->resolve(avatars);
        if (a && a->origin() == origin) res.avatars_url = a->str();
    }
    res.token_in_protocol = v.str("room_auth") == "subprotocol";
    res.saves = v.flag("saves");
    res.status = SessionStatus::Ok;
    return res;
}

RoomSocket room_socket(const SessionResult& session) {
    RoomSocket s;
    if (session.token_in_protocol) {
        s.url = session.room_url;
        s.protocols = {kRoomProtocol, kTokenProtocolPrefix + session.token};
    } else {
        s.url =
            session.room_url + (session.room_url.find('?') == std::string::npos ? "?" : "&") + "token=" + session.token;
    }
    return s;
}

}  // namespace webspace::core
