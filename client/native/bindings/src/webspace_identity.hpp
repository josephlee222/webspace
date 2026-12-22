#pragma once
// WebspaceIdentity: the root-identity maths for GDScript: per-server seeds,
// the recovery phrase and the .wsid backup file. Pure static functions, safe
// on worker threads (open_backup and seal_backup take about half a second:
// call them from WorkerThreadPool).

#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

namespace webspace {

class WebspaceIdentity : public godot::Object {
    GDCLASS(WebspaceIdentity, godot::Object)

protected:
    static void _bind_methods();

public:
    // 32-byte seed for origin; empty if root is not 32 bytes.
    static godot::PackedByteArray derive_seed(const godot::PackedByteArray& root, const godot::String& origin);
    static godot::PackedStringArray phrase(const godot::PackedByteArray& root);
    // {ok, root, error ("word_count", "unknown_word", "checksum"), word (index)}
    static godot::Dictionary read_phrase(const godot::PackedStringArray& words);
    static int word_index(const godot::String& word);
    static godot::PackedStringArray suggest_words(const godot::String& prefix, int max);
    // random: 40 bytes from Crypto.generate_random_bytes. Empty on failure.
    static godot::PackedByteArray seal_backup(const godot::PackedByteArray& payload, const godot::String& password,
                                              const godot::PackedByteArray& random);
    // {ok, payload, error ("not_backup", "version", "cost", "wrong_password", "out_of_memory")}
    static godot::Dictionary open_backup(const godot::PackedByteArray& file, const godot::String& password);
    // Handing a server's key to a browser (core handover.hpp): the public key
    // of a 32-byte secret, a message sealed to one (random: 56 bytes from
    // Crypto.generate_random_bytes), and opening it. Empty on failure.
    static godot::PackedByteArray handover_key(const godot::PackedByteArray& secret);
    static godot::PackedByteArray seal_handover(const godot::PackedByteArray& payload,
                                                const godot::PackedByteArray& receiver, const godot::String& context,
                                                const godot::PackedByteArray& random);
    static godot::PackedByteArray open_handover(const godot::PackedByteArray& message,
                                                const godot::PackedByteArray& secret, const godot::String& context);
    // A QR code's modules, row by row (1 dark), as many as its side squared;
    // empty when `text` is too long.
    static godot::PackedByteArray qr_code(const godot::String& text);
    // The OS vault for the identity file: "dpapi" on Windows, "" where the
    // native side has none (Android's is in Java). Signs `message` (its UTF-8
    // bytes) with the Ed25519 key of a 32-byte seed: base64url without
    // padding, as wsd reads it; "" for a bad seed.
    static godot::String sign_text(const godot::PackedByteArray& seed, const godot::String& message);
    static godot::String vault_kind();
    // Empty when the OS refused or there is no vault.
    static godot::PackedByteArray vault_protect(const godot::PackedByteArray& secret);
    static godot::PackedByteArray vault_unprotect(const godot::PackedByteArray& blob);
};

}  // namespace webspace
