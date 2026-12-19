package io.github.josephlee222.webspace.platform;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Log;

import java.security.KeyStore;
import java.util.Arrays;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Wraps the identity file with an AES-256-GCM key that lives in the Android
 * Keystore (hardware-backed where the phone has it) and never leaves it, so
 * a copied file is useless on another phone (v0.3 M15-B).
 *
 * Called from GDScript through JavaClassWrapper (client/platform/key_vault.gd),
 * static methods only. Blob: 12-byte IV, then ciphertext with its 16-byte tag.
 * Failures return an empty array; the caller keeps the plain file instead.
 */
public final class IdentityVault {
    private static final String TAG = "WebspaceVault";
    private static final String STORE = "AndroidKeyStore";
    private static final String ALIAS = "webspace-identity-1";
    private static final String TRANSFORM = "AES/GCM/NoPadding";
    private static final int IV_BYTES = 12;
    private static final int TAG_BITS = 128;
    private static final byte[] EMPTY = new byte[0];

    private IdentityVault() {}

    /** True when the Keystore answers (it can be missing on odd builds). */
    public static boolean available() {
        try {
            return key(true) != null;
        } catch (Exception e) {
            Log.w(TAG, "keystore unavailable", e);
            return false;
        }
    }

    public static byte[] protect(byte[] secret) {
        try {
            Cipher cipher = Cipher.getInstance(TRANSFORM);
            cipher.init(Cipher.ENCRYPT_MODE, key(true));  // the Keystore picks the IV
            byte[] iv = cipher.getIV();
            byte[] sealed = cipher.doFinal(secret);
            if (iv == null || iv.length != IV_BYTES) {
                return EMPTY;
            }
            byte[] out = Arrays.copyOf(iv, IV_BYTES + sealed.length);
            System.arraycopy(sealed, 0, out, IV_BYTES, sealed.length);
            return out;
        } catch (Exception e) {
            Log.w(TAG, "protect failed", e);
            return EMPTY;
        }
    }

    public static byte[] unprotect(byte[] blob) {
        if (blob == null || blob.length <= IV_BYTES) {
            return EMPTY;
        }
        try {
            SecretKey key = key(false);
            if (key == null) {
                return EMPTY;  // made on another phone, or the app's data was cleared
            }
            Cipher cipher = Cipher.getInstance(TRANSFORM);
            cipher.init(Cipher.DECRYPT_MODE, key, new GCMParameterSpec(TAG_BITS, blob, 0, IV_BYTES));
            return cipher.doFinal(blob, IV_BYTES, blob.length - IV_BYTES);
        } catch (Exception e) {
            Log.w(TAG, "unprotect failed", e);
            return EMPTY;
        }
    }

    private static synchronized SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance(STORE);
        store.load(null);
        if (store.containsAlias(ALIAS)) {
            return (SecretKey) store.getKey(ALIAS, null);
        }
        if (!create) {
            return null;
        }
        KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE);
        gen.init(new KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                         .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                         .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                         .setKeySize(256)
                         .build());
        return gen.generateKey();
    }
}
