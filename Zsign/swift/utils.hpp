//
//  p12_password_check.hpp
//  feather
//
//  Created by HAHALOSAH on 8/6/24.
//

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

NS_ASSUME_NONNULL_BEGIN
bool p12_password_check(NSString * _Nullable file, NSString * _Nullable pass);
/// Returns true if the P12 private key matches any of the given certificate DER blobs
/// (typically mobileprovision DeveloperCertificates).
bool p12_matches_any_certificate(NSString * _Nullable file, NSString * _Nullable pass, NSArray<NSData *> * _Nullable certificates);
void password_check_fix(NSString *path);
void password_check_fix_free(NSString *path);

/// One verified CMS signer fingerprint and raw XML entitlement plist per native Mach-O slice.
NSArray<NSDictionary<NSString *, NSData *> *> * _Nullable ksign_macho_signing_slots(NSData *executable);
/// Extracts the encapsulated plist only after verifying the Apple provisioning CMS.
NSData * _Nullable ksign_provisioning_plist(NSData *profile);
/// Requires the given password, a private key, and its own matching, currently valid certificate.
NSData * _Nullable ksign_p12_signer_sha256(NSData *p12Data, NSString *password);
NS_ASSUME_NONNULL_END
#ifdef __cplusplus
}
#endif
