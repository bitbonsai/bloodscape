// Minimal macOS platform authenticator bridge (LocalAuthentication + Security Keychain P-256).
// Compiled only on macOS via pkg/webauthn/package.blood.
// NEVER called from sandboxed page processes; invoked only by the unsandboxed parent process.
// Runs prompts asynchronously on a background GCD queue so front_loop never blocks.

#import <Foundation/Foundation.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// Error codes returned by C helpers:
//   -1: invalid args
//   -2: invalid tag / profile
//   -3: user cancelled / LA failed / timed out
//   -4: Keychain / SecKey error or not found
//   -5: sign/pubkey error
//   -6: output buffer error
//   -7: invalid public key length
//   -8: InvalidStateError (excluded credential already exists)
//   -9: busy (another platform request is already active)

typedef struct {
    int busy;
    int done;
    int cancelled;
    uint64_t req_id;
    int32_t rc;
    uint32_t uv_verified;
    uint8_t out_buf[80];
    size_t out_len;
    uint8_t matched_cred[256];
    size_t matched_cred_len;
    // Active LAContext for cancellation via [LAContext invalidate]
    void *active_la_ctx; // CFTypeRef / bridged LAContext
    // Ephemeral in-memory keys for private/incognito contexts: tag -> SecKeyRef
    void *ephemeral_keys; // CFMutableDictionaryRef (NSData* -> id/SecKeyRef)
} WebAuthnAsyncState;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static WebAuthnAsyncState g_state = {0};

static NSMutableDictionary *ephemeral_dict_locked(void) {
    if (!g_state.ephemeral_keys) {
        NSMutableDictionary *d = [[NSMutableDictionary alloc] init];
        g_state.ephemeral_keys = (__bridge_retained void *)d;
    }
    return (__bridge NSMutableDictionary *)g_state.ephemeral_keys;
}

static NSData *make_key_tag(
    const uint8_t *profile_id, size_t profile_len,
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len
) {
    if (!profile_id || profile_len == 0 || profile_len > 128) return nil;
    if (!rp_id || rp_len == 0 || rp_len > 255) return nil;
    if (!cred_id || cred_len == 0 || cred_len > 255) return nil;
    const char *prefix = "bloodscape.webauthn.";
    size_t plen = strlen(prefix);
    NSMutableData *tag = [NSMutableData dataWithCapacity:plen + profile_len + 1 + rp_len + 1 + cred_len];
    [tag appendBytes:prefix length:plen];
    [tag appendBytes:profile_id length:profile_len];
    uint8_t sep = ':';
    [tag appendBytes:&sep length:1];
    [tag appendBytes:rp_id length:rp_len];
    [tag appendBytes:&sep length:1];
    [tag appendBytes:cred_id length:cred_len];
    return tag;
}

/// Always require real user verification/presence via LocalAuthentication (Touch ID / password).
/// Never skips the prompt. Returns YES if verified, NO on cancel/timeout/failure.
/// Stores active LAContext in g_state.active_la_ctx so bloodscape_webauthn_cancel() can invalidate it.
static BOOL prompt_user_verification(
    uint64_t req_id,
    uint32_t timeout_ms,
    NSString *reason,
    LAContext * __autoreleasing *out_ctx,
    uint32_t *out_uv
) {
    if (out_uv) *out_uv = 0;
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

    pthread_mutex_lock(&g_lock);
    if (g_state.cancelled || g_state.req_id != req_id) {
        pthread_mutex_unlock(&g_lock);
        return NO;
    }
    if (g_state.active_la_ctx) {
        CFRelease(g_state.active_la_ctx);
    }
    g_state.active_la_ctx = (__bridge_retained void *)ctx;
    pthread_mutex_unlock(&g_lock);

    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BOOL ok = NO;
    [ctx evaluatePolicy:policy localizedReason:reason reply:^(BOOL success, NSError * _Nullable evalErr) {
        (void)evalErr;
        ok = success;
        dispatch_semaphore_signal(sem);
    }];

    uint32_t clamped = timeout_ms;
    if (clamped < 1000) clamped = 1000;
    if (clamped > 300000) clamped = 300000;
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)clamped * (int64_t)NSEC_PER_MSEC);
    if (dispatch_semaphore_wait(sem, deadline) != 0) {
        [ctx invalidate];
        ok = NO;
    }

    pthread_mutex_lock(&g_lock);
    BOOL was_cancelled = g_state.cancelled || g_state.req_id != req_id;
    if (g_state.active_la_ctx == (__bridge void *)ctx) {
        CFRelease(g_state.active_la_ctx);
        g_state.active_la_ctx = NULL;
    }
    pthread_mutex_unlock(&g_lock);

    if (was_cancelled || !ok) {
        [ctx invalidate];
        return NO;
    }
    if (out_ctx) *out_ctx = ctx;
    if (out_uv) *out_uv = 1;
    return YES;
}

static BOOL keychain_key_exists(NSData *tag, uint32_t ephemeral) {
    if (ephemeral) {
        pthread_mutex_lock(&g_lock);
        BOOL found = (ephemeral_dict_locked()[tag] != nil);
        pthread_mutex_unlock(&g_lock);
        return found;
    }
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: tag,
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecReturnAttributes: @YES,
    };
    CFTypeRef item = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)query, &item);
    if (item) CFRelease(item);
    return (st == errSecSuccess);
}

static void delete_key_internal(NSData *tag, uint32_t ephemeral) {
    if (ephemeral) {
        pthread_mutex_lock(&g_lock);
        [ephemeral_dict_locked() removeObjectForKey:tag];
        pthread_mutex_unlock(&g_lock);
        return;
    }
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassKey,
        (id)kSecAttrApplicationTag: tag,
        (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
    };
    SecItemDelete((__bridge CFDictionaryRef)query);
}

/// Parse packed length-prefixed ID list (`u16_be len || bytes`) into NSArray<NSData *>.
static NSArray<NSData *> *unpack_id_list(const uint8_t *buf, size_t len) {
    NSMutableArray<NSData *> *list = [NSMutableArray array];
    size_t at = 0;
    while (at + 2 <= len) {
        size_t n = ((size_t)buf[at] << 8) | (size_t)buf[at + 1];
        at += 2;
        if (n == 0 || at + n > len) break;
        [list addObject:[NSData dataWithBytes:buf + at length:n]];
        at += n;
    }
    return list;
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

/// Start an asynchronous P-256 key creation on a background GCD queue.
/// Returns 0 if started, -9 if another request is active, -1/-2 on invalid args.
int32_t bloodscape_webauthn_start_create(
    uint64_t req_id,
    const uint8_t *profile_id, size_t profile_len,
    uint32_t ephemeral,
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len,
    const uint8_t *exclude_packed, size_t exclude_len,
    uint32_t timeout_ms
) {
    @autoreleasepool {
        NSData *tag = make_key_tag(profile_id, profile_len, rp_id, rp_len, cred_id, cred_len);
        if (!tag) return -2;
        NSData *profData = [NSData dataWithBytes:profile_id length:profile_len];
        NSData *rpData = [NSData dataWithBytes:rp_id length:rp_len];
        NSArray<NSData *> *excluded = (exclude_packed && exclude_len > 0)
            ? unpack_id_list(exclude_packed, exclude_len)
            : @[];

        pthread_mutex_lock(&g_lock);
        if (g_state.busy) {
            pthread_mutex_unlock(&g_lock);
            return -9;
        }
        g_state.busy = 1;
        g_state.done = 0;
        g_state.cancelled = 0;
        g_state.req_id = req_id;
        g_state.rc = 0;
        g_state.uv_verified = 0;
        g_state.out_len = 0;
        g_state.matched_cred_len = 0;
        pthread_mutex_unlock(&g_lock);

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                int32_t rc = -4;
                uint32_t uv = 0;
                uint8_t pub[65];
                memset(pub, 0, sizeof(pub));

                // Check excludeCredentials against Keychain/ephemeral store BEFORE prompting
                BOOL conflict = NO;
                for (NSData *exId in excluded) {
                    NSData *exTag = make_key_tag(
                        profData.bytes, profData.length,
                        rpData.bytes, rpData.length,
                        exId.bytes, exId.length
                    );
                    if (exTag && keychain_key_exists(exTag, ephemeral)) {
                        conflict = YES;
                        break;
                    }
                }
                if (conflict) {
                    rc = -8;
                } else {
                    NSString *rpStr = [[NSString alloc] initWithData:rpData encoding:NSUTF8StringEncoding];
                    NSString *reason = rpStr ? [NSString stringWithFormat:@"Create passkey for %@", rpStr] : @"Create passkey";
                    LAContext *laCtx = nil;
                    if (!prompt_user_verification(req_id, timeout_ms, reason, &laCtx, &uv)) {
                        rc = -3;
                    } else if (ephemeral) {
                        // In-memory non-permanent P-256 key for private/incognito contexts
                        CFErrorRef cfErr = NULL;
                        NSDictionary *attrs = @{
                            (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                            (id)kSecAttrKeySizeInBits: @256,
                            (id)kSecPrivateKeyAttrs: @{
                                (id)kSecAttrIsPermanent: @NO,
                            },
                        };
                        SecKeyRef privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)attrs, &cfErr);
                        if (!privKey) {
                            if (cfErr) CFRelease(cfErr);
                            rc = -4;
                        } else {
                            SecKeyRef pubKey = SecKeyCopyPublicKey(privKey);
                            if (pubKey) {
                                CFDataRef pubData = SecKeyCopyExternalRepresentation(pubKey, &cfErr);
                                CFRelease(pubKey);
                                if (pubData) {
                                    NSData *nsPub = (__bridge_transfer NSData *)pubData;
                                    if (nsPub.length == 65) {
                                        memcpy(pub, nsPub.bytes, 65);
                                        pthread_mutex_lock(&g_lock);
                                        BOOL aborted = g_state.cancelled || g_state.req_id != req_id;
                                        if (!aborted) {
                                            ephemeral_dict_locked()[tag] = (__bridge id)privKey;
                                            rc = 65;
                                        } else {
                                            rc = -3;
                                        }
                                        pthread_mutex_unlock(&g_lock);
                                    } else {
                                        rc = -7;
                                    }
                                } else {
                                    if (cfErr) CFRelease(cfErr);
                                    rc = -6;
                                }
                            } else {
                                rc = -5;
                            }
                            CFRelease(privKey);
                        }
                    } else {
                        // Persistent Keychain / Secure Enclave P-256 key with userPresence ACL
                        CFErrorRef cfErr = NULL;
                        SecAccessControlRef acl = SecAccessControlCreateWithFlags(
                            kCFAllocatorDefault,
                            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                            kSecAccessControlPrivateKeyUsage | kSecAccessControlUserPresence,
                            &cfErr
                        );
                        if (cfErr) { CFRelease(cfErr); cfErr = NULL; }

                        SecKeyRef privKey = NULL;
                        if (acl) {
                            NSMutableDictionary *sePriv = [@{
                                (id)kSecAttrIsPermanent: @YES,
                                (id)kSecAttrApplicationTag: tag,
                                (id)kSecAttrAccessControl: (__bridge id)acl,
                            } mutableCopy];
                            if (laCtx) sePriv[(id)kSecUseAuthenticationContext] = laCtx;
                            NSDictionary *seAttrs = @{
                                (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                (id)kSecAttrKeySizeInBits: @256,
                                (id)kSecAttrTokenID: (id)kSecAttrTokenIDSecureEnclave,
                                (id)kSecPrivateKeyAttrs: sePriv,
                            };
                            privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)seAttrs, &cfErr);
                            if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
                        }
                        if (!privKey) {
                            // Tier 2: Keychain P-256 with kSecAttrAccessControl (userPresence)
                            SecAccessControlRef kcAcl = SecAccessControlCreateWithFlags(
                                kCFAllocatorDefault,
                                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                kSecAccessControlUserPresence,
                                &cfErr
                            );
                            if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
                            if (kcAcl) {
                                NSMutableDictionary *kcPriv = [@{
                                    (id)kSecAttrIsPermanent: @YES,
                                    (id)kSecAttrApplicationTag: tag,
                                    (id)kSecAttrAccessControl: (__bridge id)kcAcl,
                                } mutableCopy];
                                if (laCtx) kcPriv[(id)kSecUseAuthenticationContext] = laCtx;
                                NSDictionary *kcAttrs = @{
                                    (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                    (id)kSecAttrKeySizeInBits: @256,
                                    (id)kSecPrivateKeyAttrs: kcPriv,
                                };
                                privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)kcAttrs, &cfErr);
                                CFRelease(kcAcl);
                                if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
                            }
                        }
                        if (!privKey) {
                            // Tier 3: Login Keychain software P-256 fallback (e.g. errSecMissingEntitlement / -34018
                            // without keychain-access-groups entitlement). Still gated by mandatory parent LAContext
                            // Touch ID verification before every create() and get().
                            NSDictionary *plainAttrs = @{
                                (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                (id)kSecAttrKeySizeInBits: @256,
                                (id)kSecPrivateKeyAttrs: @{
                                    (id)kSecAttrIsPermanent: @YES,
                                    (id)kSecAttrApplicationTag: tag,
                                    (id)kSecAttrAccessible: (id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                },
                            };
                            privKey = SecKeyCreateRandomKey((__bridge CFDictionaryRef)plainAttrs, &cfErr);
                            if (cfErr) { CFRelease(cfErr); cfErr = NULL; }
                        }
                        if (acl) CFRelease(acl);

                        if (!privKey) {
                            rc = -4;
                        } else {
                            // If cancelled while creating, delete the newly created key immediately
                            pthread_mutex_lock(&g_lock);
                            BOOL aborted = g_state.cancelled || g_state.req_id != req_id;
                            pthread_mutex_unlock(&g_lock);
                            if (aborted) {
                                CFRelease(privKey);
                                delete_key_internal(tag, 0);
                                rc = -3;
                            } else {
                                SecKeyRef pubKey = SecKeyCopyPublicKey(privKey);
                                CFRelease(privKey);
                                if (!pubKey) {
                                    delete_key_internal(tag, 0);
                                    rc = -5;
                                } else {
                                    CFDataRef pubData = SecKeyCopyExternalRepresentation(pubKey, &cfErr);
                                    CFRelease(pubKey);
                                    if (!pubData) {
                                        if (cfErr) CFRelease(cfErr);
                                        delete_key_internal(tag, 0);
                                        rc = -6;
                                    } else {
                                        NSData *nsPub = (__bridge_transfer NSData *)pubData;
                                        if (nsPub.length == 65) {
                                            memcpy(pub, nsPub.bytes, 65);
                                            rc = 65;
                                        } else {
                                            delete_key_internal(tag, 0);
                                            rc = -7;
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                BOOL need_kc_delete = NO;
                pthread_mutex_lock(&g_lock);
                if (g_state.req_id == req_id) {
                    if (g_state.cancelled && rc == 65) {
                        if (ephemeral) {
                            [ephemeral_dict_locked() removeObjectForKey:tag];
                        } else {
                            need_kc_delete = YES;
                        }
                        rc = -3;
                    }
                    g_state.rc = rc;
                    g_state.uv_verified = uv;
                    if (rc == 65) {
                        memcpy(g_state.out_buf, pub, 65);
                        g_state.out_len = 65;
                    }
                    g_state.done = 1;
                }
                pthread_mutex_unlock(&g_lock);
                if (need_kc_delete) {
                    delete_key_internal(tag, 0);
                }
            }
        });
        return 0;
    }
}

/// Start an asynchronous assertion signing on a background GCD queue.
/// Pre-checks Keychain for matching allowCredentials BEFORE prompting; prompts once; aborts immediately on cancel.
int32_t bloodscape_webauthn_start_get(
    uint64_t req_id,
    const uint8_t *profile_id, size_t profile_len,
    uint32_t ephemeral,
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *allow_packed, size_t allow_len,
    const uint8_t *data, size_t data_len,
    uint32_t timeout_ms
) {
    @autoreleasepool {
        if (!profile_id || profile_len == 0 || !rp_id || rp_len == 0 || !data || data_len == 0) return -1;
        NSData *profData = [NSData dataWithBytes:profile_id length:profile_len];
        NSData *rpData = [NSData dataWithBytes:rp_id length:rp_len];
        NSData *msgData = [NSData dataWithBytes:data length:data_len];
        NSArray<NSData *> *allowed = (allow_packed && allow_len > 0)
            ? unpack_id_list(allow_packed, allow_len)
            : @[];

        pthread_mutex_lock(&g_lock);
        if (g_state.busy) {
            pthread_mutex_unlock(&g_lock);
            return -9;
        }
        g_state.busy = 1;
        g_state.done = 0;
        g_state.cancelled = 0;
        g_state.req_id = req_id;
        g_state.rc = 0;
        g_state.uv_verified = 0;
        g_state.out_len = 0;
        g_state.matched_cred_len = 0;
        pthread_mutex_unlock(&g_lock);

        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            @autoreleasepool {
                int32_t rc = -4;
                uint32_t uv = 0;
                uint8_t sig_out[80];
                size_t sig_len = 0;
                NSData *matched_cred = nil;
                NSData *matched_tag = nil;

                // 1. Pre-check Keychain/ephemeral store for first matching allowCredential BEFORE prompting.
                for (NSData *cid in allowed) {
                    NSData *t = make_key_tag(
                        profData.bytes, profData.length,
                        rpData.bytes, rpData.length,
                        cid.bytes, cid.length
                    );
                    if (t && keychain_key_exists(t, ephemeral)) {
                        matched_cred = cid;
                        matched_tag = t;
                        break;
                    }
                }

                if (!matched_cred || !matched_tag) {
                    rc = -4;
                } else {
                    // 2. Prompt ONCE with real user verification; abort immediately on user cancel (-3).
                    NSString *rpStr = [[NSString alloc] initWithData:rpData encoding:NSUTF8StringEncoding];
                    NSString *reason = rpStr ? [NSString stringWithFormat:@"Sign in to %@ with passkey", rpStr] : @"Sign in with passkey";
                    LAContext *laCtx = nil;
                    if (!prompt_user_verification(req_id, timeout_ms, reason, &laCtx, &uv)) {
                        rc = -3;
                    } else {
                        SecKeyRef privKey = NULL;
                        if (ephemeral) {
                            pthread_mutex_lock(&g_lock);
                            id stored = ephemeral_dict_locked()[matched_tag];
                            if (stored) {
                                privKey = (__bridge SecKeyRef)stored;
                                CFRetain(privKey);
                            }
                            pthread_mutex_unlock(&g_lock);
                        } else {
                            NSMutableDictionary *query = [@{
                                (id)kSecClass: (id)kSecClassKey,
                                (id)kSecAttrApplicationTag: matched_tag,
                                (id)kSecAttrKeyType: (id)kSecAttrKeyTypeECSECPrimeRandom,
                                (id)kSecReturnRef: @YES,
                            } mutableCopy];
                            if (laCtx) {
                                query[(id)kSecUseAuthenticationContext] = laCtx;
                            }
                            OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)query, (CFTypeRef *)&privKey);
                            if (st != errSecSuccess) privKey = NULL;
                        }

                        if (!privKey) {
                            rc = -4;
                        } else {
                            CFErrorRef cfErr = NULL;
                            CFDataRef sig = SecKeyCreateSignature(
                                privKey,
                                kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                (__bridge CFDataRef)msgData,
                                &cfErr
                            );
                            CFRelease(privKey);
                            if (!sig) {
                                if (cfErr) CFRelease(cfErr);
                                rc = -5;
                            } else {
                                NSData *nsSig = (__bridge_transfer NSData *)sig;
                                if (nsSig.length > 0 && nsSig.length <= sizeof(sig_out)) {
                                    memcpy(sig_out, nsSig.bytes, nsSig.length);
                                    sig_len = nsSig.length;
                                    rc = (int32_t)sig_len;
                                } else {
                                    rc = -6;
                                }
                            }
                        }
                    }
                }

                pthread_mutex_lock(&g_lock);
                if (g_state.req_id == req_id) {
                    if (g_state.cancelled) rc = -3;
                    g_state.rc = rc;
                    g_state.uv_verified = uv;
                    if (rc > 0 && matched_cred && matched_cred.length <= sizeof(g_state.matched_cred)) {
                        memcpy(g_state.out_buf, sig_out, sig_len);
                        g_state.out_len = sig_len;
                        memcpy(g_state.matched_cred, matched_cred.bytes, matched_cred.length);
                        g_state.matched_cred_len = matched_cred.length;
                    }
                    g_state.done = 1;
                }
                pthread_mutex_unlock(&g_lock);
            }
        });
        return 0;
    }
}

/// Poll whether the active async request has finished.
/// Returns: 0 = still pending, 1 = finished (copies result into buffers and resets busy), -1 = idle.
int32_t bloodscape_webauthn_poll(
    uint64_t *out_req_id,
    int32_t *out_rc,
    uint32_t *out_uv,
    uint8_t *out_data, size_t out_data_cap,
    uint8_t *out_cred, size_t out_cred_cap,
    uint32_t *out_cred_len
) {
    pthread_mutex_lock(&g_lock);
    if (!g_state.busy) {
        pthread_mutex_unlock(&g_lock);
        return -1;
    }
    if (!g_state.done) {
        pthread_mutex_unlock(&g_lock);
        return 0;
    }
    if (out_req_id) *out_req_id = g_state.req_id;
    if (out_rc) *out_rc = g_state.rc;
    if (out_uv) *out_uv = g_state.uv_verified;
    if (out_data && g_state.out_len > 0 && g_state.out_len <= out_data_cap) {
        memcpy(out_data, g_state.out_buf, g_state.out_len);
    }
    if (out_cred && g_state.matched_cred_len > 0 && g_state.matched_cred_len <= out_cred_cap) {
        memcpy(out_cred, g_state.matched_cred, g_state.matched_cred_len);
    }
    if (out_cred_len) *out_cred_len = (uint32_t)g_state.matched_cred_len;
    g_state.busy = 0;
    g_state.done = 0;
    g_state.cancelled = 0;
    pthread_mutex_unlock(&g_lock);
    return 1;
}

/// Cancel an active request (or any active request if req_id == 0) by invalidating its LAContext.
void bloodscape_webauthn_cancel(uint64_t req_id) {
    @autoreleasepool {
        LAContext *to_invalidate = nil;
        pthread_mutex_lock(&g_lock);
        if (g_state.busy && (req_id == 0 || g_state.req_id == req_id)) {
            g_state.cancelled = 1;
            if (g_state.active_la_ctx) {
                to_invalidate = (__bridge_transfer LAContext *)g_state.active_la_ctx;
                g_state.active_la_ctx = NULL;
            }
        }
        pthread_mutex_unlock(&g_lock);
        if (to_invalidate) {
            [to_invalidate invalidate];
        }
    }
}

/// Delete a stored Keychain P-256 passkey for `(profile_id, rp_id, cred_id)`. Returns 0 on success/not found.
int32_t bloodscape_webauthn_delete_key(
    const uint8_t *profile_id, size_t profile_len,
    uint32_t ephemeral,
    const uint8_t *rp_id, size_t rp_len,
    const uint8_t *cred_id, size_t cred_len
) {
    @autoreleasepool {
        NSData *tag = make_key_tag(profile_id, profile_len, rp_id, rp_len, cred_id, cred_len);
        if (!tag) return -1;
        delete_key_internal(tag, ephemeral);
        return 0;
    }
}
