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
bool p12_password_check(NSString *file, NSString *pass);
/// Returns true if the P12 private key matches any of the given certificate DER blobs
/// (typically mobileprovision DeveloperCertificates).
bool p12_matches_any_certificate(NSString *file, NSString *pass, NSArray<NSData *> *certificates);
void password_check_fix(NSString *path);
void password_check_fix_free(NSString *path);
#ifdef __cplusplus
}
#endif
