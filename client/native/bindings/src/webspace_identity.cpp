#include "webspace_identity.hpp"

#include <algorithm>
#include <array>
#include <string>
#include <vector>

#include <godot_cpp/core/class_db.hpp>

#include "core_bindings.hpp"
#include "webspace/core/handover.hpp"
#include "webspace/core/identity.hpp"
#include "webspace/core/os_vault.hpp"
#include "webspace/core/qr.hpp"
#include "webspace/core/root_identity.hpp"

using godot::D_METHOD;
using godot::Dictionary;
using godot::PackedByteArray;
using godot::PackedStringArray;
using godot::String;

namespace webspace {

namespace {

PackedByteArray to_bytes(const uint8_t* p, size_t n) {
    PackedByteArray out;
    out.resize(static_cast<int64_t>(n));
    std::copy(p, p + n, out.ptrw());
    return out;
}

// Roots, seeds and handover keys are all 32 bytes.
bool to_root(const PackedByteArray& b, std::array<uint8_t, 32>& root) {
    if (b.size() != static_cast<int64_t>(root.size())) return false;
    std::copy(b.ptr(), b.ptr() + root.size(), root.begin());
    return true;
}

std::span<const uint8_t> view(const PackedByteArray& b) {
    return {b.ptr(), static_cast<size_t>(b.size())};
}

}  // namespace

void WebspaceIdentity::_bind_methods() {
    const char* cls = "WebspaceIdentity";
    godot::ClassDB::bind_static_method(cls, D_METHOD("derive_seed", "root", "origin"), &WebspaceIdentity::derive_seed);
    godot::ClassDB::bind_static_method(cls, D_METHOD("phrase", "root"), &WebspaceIdentity::phrase);
    godot::ClassDB::bind_static_method(cls, D_METHOD("read_phrase", "words"), &WebspaceIdentity::read_phrase);
    godot::ClassDB::bind_static_method(cls, D_METHOD("word_index", "word"), &WebspaceIdentity::word_index);
    godot::ClassDB::bind_static_method(cls, D_METHOD("suggest_words", "prefix", "max"),
                                       &WebspaceIdentity::suggest_words);
    godot::ClassDB::bind_static_method(cls, D_METHOD("seal_backup", "payload", "password", "random"),
                                       &WebspaceIdentity::seal_backup);
    godot::ClassDB::bind_static_method(cls, D_METHOD("open_backup", "file", "password"),
                                       &WebspaceIdentity::open_backup);
    godot::ClassDB::bind_static_method(cls, D_METHOD("sign_text", "seed", "message"), &WebspaceIdentity::sign_text);
    godot::ClassDB::bind_static_method(cls, D_METHOD("handover_key", "secret"), &WebspaceIdentity::handover_key);
    godot::ClassDB::bind_static_method(cls, D_METHOD("seal_handover", "payload", "receiver", "context", "random"),
                                       &WebspaceIdentity::seal_handover);
    godot::ClassDB::bind_static_method(cls, D_METHOD("open_handover", "message", "secret", "context"),
                                       &WebspaceIdentity::open_handover);
    godot::ClassDB::bind_static_method(cls, D_METHOD("qr_code", "text"), &WebspaceIdentity::qr_code);
    godot::ClassDB::bind_static_method(cls, D_METHOD("vault_kind"), &WebspaceIdentity::vault_kind);
    godot::ClassDB::bind_static_method(cls, D_METHOD("vault_protect", "secret"), &WebspaceIdentity::vault_protect);
    godot::ClassDB::bind_static_method(cls, D_METHOD("vault_unprotect", "blob"), &WebspaceIdentity::vault_unprotect);
}

PackedByteArray WebspaceIdentity::derive_seed(const PackedByteArray& root, const String& origin) {
    core::Root r;
    if (!to_root(root, r)) return {};
    const auto seed = core::derive_seed(r, to_std(origin));
    return to_bytes(seed.data(), seed.size());
}

String WebspaceIdentity::sign_text(const PackedByteArray& seed, const String& message) {
    core::Identity::Seed s{};
    if (seed.size() != static_cast<int64_t>(s.size())) return {};
    std::copy(seed.ptr(), seed.ptr() + s.size(), s.begin());
    const core::Identity id(s);
    const auto sig = id.sign(std::string_view(to_std(message)));
    return to_godot(core::base64url_encode(sig));
}

PackedStringArray WebspaceIdentity::phrase(const PackedByteArray& root) {
    PackedStringArray out;
    core::Root r;
    if (!to_root(root, r)) return out;
    for (const auto& w : core::phrase_from_root(r)) out.append(to_godot(w));
    return out;
}

Dictionary WebspaceIdentity::read_phrase(const PackedStringArray& words) {
    std::vector<std::string> list;
    list.reserve(static_cast<size_t>(words.size()));
    for (int64_t i = 0; i < words.size(); ++i) list.push_back(to_std(words[i]));
    const core::PhraseResult r = core::root_from_phrase(list);
    Dictionary d;
    d["ok"] = r.root.has_value();
    d["error"] = to_godot(core::to_string(r.error));
    d["word"] = static_cast<int64_t>(r.word_index);
    d["root"] = r.root ? to_bytes(r.root->data(), r.root->size()) : PackedByteArray();
    return d;
}

int WebspaceIdentity::word_index(const String& word) {
    return core::bip39_index(to_std(word));
}

PackedStringArray WebspaceIdentity::suggest_words(const String& prefix, int max) {
    PackedStringArray out;
    for (const auto& w : core::bip39_suggest(to_std(prefix), static_cast<size_t>(std::max(max, 0))))
        out.append(to_godot(w));
    return out;
}

PackedByteArray WebspaceIdentity::seal_backup(const PackedByteArray& payload, const String& password,
                                              const PackedByteArray& random) {
    const std::string pw = to_std(password);
    const auto file = core::seal_backup(view(payload), pw, view(random));
    return to_bytes(file.data(), file.size());
}

Dictionary WebspaceIdentity::open_backup(const PackedByteArray& file, const String& password) {
    const std::string pw = to_std(password);
    const core::BackupResult r = core::open_backup(view(file), pw);
    Dictionary d;
    d["ok"] = r.ok();
    d["error"] = to_godot(core::to_string(r.error));
    d["payload"] = to_bytes(r.payload.data(), r.payload.size());
    return d;
}

PackedByteArray WebspaceIdentity::handover_key(const PackedByteArray& secret) {
    core::HandoverKey s;
    if (!to_root(secret, s)) return {};
    const auto key = core::handover_public_key(s);
    return to_bytes(key.data(), key.size());
}

PackedByteArray WebspaceIdentity::seal_handover(const PackedByteArray& payload, const PackedByteArray& receiver,
                                                const String& context, const PackedByteArray& random) {
    core::HandoverKey to;
    if (!to_root(receiver, to)) return {};
    const auto out = core::seal_handover(view(payload), to, to_std(context), view(random));
    return to_bytes(out.data(), out.size());
}

PackedByteArray WebspaceIdentity::open_handover(const PackedByteArray& message, const PackedByteArray& secret,
                                                const String& context) {
    core::HandoverKey s;
    if (!to_root(secret, s)) return {};
    const auto out = core::open_handover(view(message), s, to_std(context));
    return out ? to_bytes(out->data(), out->size()) : PackedByteArray();
}

PackedByteArray WebspaceIdentity::qr_code(const String& text) {
    const auto code = core::qr_encode(to_std(text));
    return to_bytes(code.modules.data(), code.modules.size());
}

String WebspaceIdentity::vault_kind() {
    return core::os_vault_kind() == core::OsVaultKind::Dpapi ? String("dpapi") : String();
}

PackedByteArray WebspaceIdentity::vault_protect(const PackedByteArray& secret) {
    const auto out = core::os_vault_protect(view(secret));
    return to_bytes(out.data(), out.size());
}

PackedByteArray WebspaceIdentity::vault_unprotect(const PackedByteArray& blob) {
    const auto out = core::os_vault_unprotect(view(blob));
    return to_bytes(out.data(), out.size());
}

}  // namespace webspace
