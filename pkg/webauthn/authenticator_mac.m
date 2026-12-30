// Minimal macOS platform authenticator bridge (LocalAuthentication + Security Keychain P-256).
// Compiled only on macOS via pkg/webauthn/package.blood.
// NEVER called from sandboxed page processes; invoked only by the unsandboxed parent process.

#import <Foundation/Foundation.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>
#include <stdint.h>
#include <string.h>

static NSData *make_key_tag(const uint8_t *rp_id, size_t rp_len, const uint8_t *cred_id, size_t cred_len) {
    if (!rp_id || rp_len == 0 || rp_len > 255 || !cred_id || cred_len == 0 || cred_len > 255) {
        return nil;
    }
    NSMutableData *tag = [NSMutableData dataWithCapacity:24 + rp_len + 1 + cred_len];
    const char *prefix = "bloodscape.webauthn.";
    [tag appendBytes:prefix length:strlen(prefix)];
    [tag appendBytes:rp_id length:rp_len];
    uint8_t sep = ':';
    [tag appendBytes:&sep length:1];
    [tag appendBytes:cred_id length:cred_len];
    return tag;
}

static BOOL verify_user_if_required(uint32_t require_uv, NSString *reason, LAContext * __autoreleasing *out_ctx) {
    if (!require_uv) {
        if (out_ctx) *out_ctx = nil;
        return YES;
    }
    LAContext *ctx = [[LAContext alloc] init];
    NSError *err = nil;
    LAPolicy policy = LAPolicyDeviceOwnerAuthenticationWithBiometrics;
    if (![ctx canEvaluatePolicy:policy error:&err]) {
        policy = LAPolicyDeviceOwnerAuthentication;
        err = nil;
        if (![ctx canEvaluatePolicy:policy error:&err]) {
            return NO;
        }
    }
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL ok = NO;
    [ctx evaluatePolicy:policy localizedReason:reason reply:^(BOOL success, NSError * _Nullable evalErr) {
        (void)evalErr;
        ok = success;
        dispatch_semaphore_signal(sem);
    }];
    dispatch_time_t timeout = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC));
    if (dispatch_semaphore_wait(sem, timeout) != 0) {
        [ctx invalidate];
        return NO;
    }
    if (ok && out_ctx) *out_ctx = ctx;
    return ok;
}

/// Returns 1 if a user-verifying platform authenticator (Touch ID / macOS user auth) is available.
uint32_t bloodscape_webauthn_is_uvpaa(void) {
    @autoreleasepool {
        LAContext *ctx = [[LAContext alloc] init];
        NSError *err = nil;
        if ([ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&err]) {
            return 1;
        }
        err = nil;
        if ([ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&err]) {
            return 1;
        }
        return 0;
    }
}

/// Generate a P-256 keypair in macOS Keychain (Secure Enclave when available, Keychain fallback).
/// Writes the 65-byte uncompressed X9.62 public key (`04 || X || Y`) into `out_pubkey`.
/// Returns 65 on success, or negative error code on failure.
int32_t bloodscape_webauthn_create_key(
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len,
    uint32_t require_uv,
    uint8_t *out_pubkey, size_t out_pubkey_len
) {
    @autoreleasepool {
        if (!out_pubkey || out_pubkey_len < 65) return -1;
        NSData *tag = make_key_tag(rp_id, rp_len, cred_id, cred_len);
        if (!tag) return -2;

        NSString *rpStr = [[NSString alloc] initWithBytes:rp_id length:rp_len encoding:NSUTF8StringEncoding];
        NSString *reason = rpStr ? [NSString stringWithFormat:@"Create passkey for %@", rpStr] : @"Create passkey";
        LAContext *laCtx = nil;
        if (!verify_user_if_required(require_uv, reason, &laCtx)) {
            return -3;
        }

        // Try Secure Enclave first; fall back to standard Keychain P-256 on VMs/headless Macs without SE.
        SecKeyRef privKey = NULL;
        CFErrorRef cfErr = NULL;
        NSMutableDictionary *seAttrs = [@{
            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
            (id)kSecAttrKeySizeInBits: @256,
            (id)kSecAttrTokenID: (id)kSecAttrTokenIDSecureEnclave,
            (id)kSecPrivateKeyAttrs: @{
                (id)kSecAttrIsPermanent: @YES,
                (id)kSecAttrApplicationTag: tag,
                (id)kSecAttrAccessible: (id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            },
        } mutableCopy];
        privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)seAttrs, &cfErr);
        if (!privKey) {
            if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
            NSDictionary *kcAttrs = @{
                (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                (id)kSecAttrKeySizeInBits: @256,
                (id)kSecPrivateKeyAttrs: @{
                    (id)kSecAttrIsPermanent: @YES,
                    (id)kSecAttrApplicationTag: tag,
                    (id)kSecAttrAccessible: (id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                },
            };
            privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)kcAttrs, &cfErr);
            if (!privKey) {
                if (cfErr) CFRelease(cfErr);
                return -4;
            }
        }

        SecKeyRef pubKey = SecKeyCopyPublicKey(privKey);
        CFRelease(privKey);
        if (!pubKey) return -5;

        CFDataRef pubData = SecKeyCopyExternalRepresentation(pubKey, &cfErr);
        CFRelease(pubKey);
        if (!pubData) {
            if (cfErr) CFRelease(cfErr);
            return -6;
        }

        NSData *nsPub = (__bridge_transfer NSData *)pubData;
        if (nsPub.length != 65) return -7;
        memcpy(out_pubkey, nsPub.bytes, 65);
        return 65;
    }
}

/// Sign `data` (authData || SHA-256(clientDataJSON)) using the stored Keychain P-256 key.
/// Writes ASN.1 DER ECDSA signature into `out_sig` and returns its byte length (>0), or negative on error.
int32_t bloodscape_webauthn_sign(
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len,
    const uint8_t *data, size_t data_len,
    uint32_t require_uv,
    uint8_t *out_sig, size_t out_sig_len
) {
    @autoreleasepool {
        if (!data || data_len == 0 || !out_sig || out_sig_len < 72) return -1;
        NSData *tag = make_key_tag(rp_id, rp_len, cred_id, cred_len);
        if (!tag) return -2;

        NSString *rpStr = [[NSString alloc] initWithBytes:rp_id length:rp_len encoding:NSUTF8StringEncoding];
        NSString *reason = rpStr ? [NSString stringWithFormat:@"Sign in to %@ with passkey", rpStr] : @"Sign in with passkey";
        LAContext *laCtx = nil;
        if (!verify_user_if_required(require_uv, reason, &laCtx)) {
            return -3;
        }

        NSMutableDictionary *query = [@{
            (id)kSecClass: (id)kSecClassKey,
            (id)kSecAttrApplicationTag: tag,
            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
            (id)kSecReturnRef: @YES,
        } mutableCopy];
        if (laCtx) {
            query[(id)kSecUseAuthenticationContext] = laCtx;
        }

        SecKeyRef privKey = NULL;
        OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&privKey);
        if (st != errSecSuccess || !privKey) {
            return -4;
        }

        NSData *msg = [NSData dataWithBytes:data length:data_len];
        CFErrorRef cfErr = NULL;
        CFDataRef sig = SecKeyCreateSignature(
            privKey,
            kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
            (__bridge CFDataRef)msg,
            &cfErr
        );
        CFRelease(privKey);
        if (!sig) {
            if (cfErr) CFRelease(cfErr);
            return -5;
        }

        NSData *nsSig = (__bridge_transfer NSData *)sig;
        if (nsSig.length == 0 || nsSig.length > out_sig_len) return -6;
        memcpy(out_sig, nsSig.bytes, nsSig.length);
        return (int32_t)nsSig.length;
    }
}

/// Delete a stored Keychain P-256 passkey for `(rp_id, cred_id)`. Returns 0 on success/not found.
int32_t bloodscape_webauthn_delete_key(
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len
) {
    @autoreleasepool {
        NSData *tag = make_key_tag(rp_id, rp_len, cred_id, cred_len);
        if (!tag) return -1;
        NSDictionary *query = @{
            (id)kSecClass: (id)kSecClassKey,
            (id)kSecAttrApplicationTag: tag,
            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        };
        OSStatus st = SecItemDelete((__bridge CFDictionaryRef)query);
        return (st == errSecSuccess || st == errSecItemNotFound) ? 0 : -2;
    }
}
