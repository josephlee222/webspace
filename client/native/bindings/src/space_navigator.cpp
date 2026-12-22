#include "space_navigator.hpp"

#include <godot_cpp/core/class_db.hpp>

#include "core_bindings.hpp"
#include "transports.hpp"

using godot::D_METHOD;
using godot::Dictionary;
using godot::String;

namespace webspace {

namespace {

const char* error_code(core::NavError e) {
    switch (e) {
        case core::NavError::None:
            return "";
        case core::NavError::BadAddress:
            return "bad_address";
        case core::NavError::NotSecure:
            return "not_secure";
        case core::NavError::NotFound:
            return "not_found";
        case core::NavError::Network:
            return "network";
        case core::NavError::HttpError:
            return "http_error";
        case core::NavError::TooLarge:
            return "too_large";
        case core::NavError::UpdateNeeded:
            return "update_needed";
        case core::NavError::InvalidManifest:
            return "invalid_manifest";
        case core::NavError::TooManyRedirects:
            return "too_many_redirects";
        case core::NavError::OtherSite:
            return "other_site";
        case core::NavError::Cancelled:
            return "cancelled";
    }
    return "unknown";
}

}  // namespace

void SpaceNavigator::_bind_methods() {
    godot::ClassDB::bind_method(D_METHOD("navigate", "input", "site"), &SpaceNavigator::navigate, DEFVAL(String()));
    godot::ClassDB::bind_method(D_METHOD("cancel"), &SpaceNavigator::cancel);
    godot::ClassDB::bind_method(D_METHOD("is_busy"), &SpaceNavigator::is_busy);
    godot::ClassDB::bind_method(D_METHOD("_emit_resolved", "id", "result"), &SpaceNavigator::emit_resolved);
    ADD_SIGNAL(godot::MethodInfo("resolved", godot::PropertyInfo(godot::Variant::INT, "id"),
                                 godot::PropertyInfo(godot::Variant::DICTIONARY, "result")));
}

SpaceNavigator::SpaceNavigator()
    : transport_(make_http_transport()), alive_(std::make_shared<std::atomic<bool>>(true)) {}

SpaceNavigator::~SpaceNavigator() {
    alive_->store(false);
    cancel();
    reap(true);
}

void SpaceNavigator::reap(bool all) {
    std::vector<std::unique_ptr<Run>> finished;
    {
        std::lock_guard lock(mu_);
        for (auto it = runs_.begin(); it != runs_.end();) {
            if (all || (*it)->done.load()) {
                finished.push_back(std::move(*it));
                it = runs_.erase(it);
            } else {
                ++it;
            }
        }
    }
    for (auto& r : finished) {
        if (r->thread.joinable()) r->thread.join();
    }
}

void SpaceNavigator::cancel() {
    std::lock_guard lock(mu_);
    for (auto& r : runs_) r->cancel.store(true);
}

bool SpaceNavigator::is_busy() const {
    auto* self = const_cast<SpaceNavigator*>(this);
    std::lock_guard lock(self->mu_);
    for (const auto& r : runs_) {
        if (!r->done.load() && !r->cancel.load()) return true;
    }
    return false;
}

int64_t SpaceNavigator::navigate(const String& input, const String& site) {
    cancel();     // a newer navigation wins
    reap(false);  // join threads that already finished
    const int64_t id = next_id_++;
    auto run = std::make_unique<Run>();
    Run* r = run.get();
    const uint64_t self = get_instance_id();
    auto alive = alive_;
    core::HttpTransport* http = transport_.get();
    const std::string text = to_std(input);
    const std::string only = to_std(site);
    r->thread = std::thread([r, self, alive, http, text, only, id] {
        core::Navigator nav(*http, only);
        core::Navigation n = nav.resolve(text, &r->cancel);
        if (!r->cancel.load() && alive->load()) {
            Dictionary d;
            d["ok"] = n.ok();
            d["error"] = error_code(n.error);
            d["message"] = to_godot(n.message);
            d["http_status"] = n.http_status;
            d["url"] = !n.address.empty() ? to_godot(n.address) : n.requested ? to_godot(n.requested->str()) : String();
            d["fragment"] = to_godot(n.fragment);
            d["manifest"] = n.manifest ? manifest_to_dict(*n.manifest) : Dictionary();
            if (godot::Object* obj = godot::ObjectDB::get_instance(self)) {
                obj->call_deferred("_emit_resolved", id, d);
            }
        }
        r->done.store(true);
    });
    std::lock_guard lock(mu_);
    runs_.push_back(std::move(run));
    return id;
}

void SpaceNavigator::emit_resolved(int64_t id, const Dictionary& result) {
    reap(false);
    emit_signal("resolved", id, result);
}

void NavigationHistory::_bind_methods() {
    godot::ClassDB::bind_method(D_METHOD("visit", "url"), &NavigationHistory::visit);
    godot::ClassDB::bind_method(D_METHOD("replace", "url"), &NavigationHistory::replace);
    godot::ClassDB::bind_method(D_METHOD("can_back"), &NavigationHistory::can_back);
    godot::ClassDB::bind_method(D_METHOD("can_forward"), &NavigationHistory::can_forward);
    godot::ClassDB::bind_method(D_METHOD("back"), &NavigationHistory::back);
    godot::ClassDB::bind_method(D_METHOD("forward"), &NavigationHistory::forward);
    godot::ClassDB::bind_method(D_METHOD("current"), &NavigationHistory::current);
    godot::ClassDB::bind_method(D_METHOD("size"), &NavigationHistory::size);
    godot::ClassDB::bind_method(D_METHOD("set_state", "state"), &NavigationHistory::set_state);
    godot::ClassDB::bind_method(D_METHOD("state"), &NavigationHistory::state);
}

void NavigationHistory::visit(const String& url) {
    h_.visit(to_std(url));
}
void NavigationHistory::replace(const String& url) {
    h_.replace(to_std(url));
}
String NavigationHistory::back() {
    return to_godot(h_.back());
}
String NavigationHistory::forward() {
    return to_godot(h_.forward());
}
String NavigationHistory::current() const {
    return to_godot(h_.current());
}
void NavigationHistory::set_state(const String& state) {
    h_.set_state(to_std(state));
}
String NavigationHistory::state() const {
    return to_godot(h_.state());
}

}  // namespace webspace
