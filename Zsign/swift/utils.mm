//
//  p12_password_check.cpp
//  feather
//
//  Created by HAHALOSAH on 8/6/24.
//

#include "utils.hpp"
#include "common.h"

#include <openssl/pem.h>
#include <openssl/cms.h>
#include <openssl/err.h>
#include <openssl/provider.h>
#include <openssl/pkcs12.h>
#include <openssl/conf.h>
#include <openssl/evp.h>
#include <openssl/x509.h>

#import <Security/Security.h>
#include <mach/machine.h>
#include <string>
#include <time.h>
#include <type_traits>

using namespace std;

bool p12_password_check(NSString *file, NSString *pass) {
	if (file.length == 0) {
		return false;
	}
	// Prefer filesystem representation over UTF8 cString (Chinese paths / NFD).
	const char *fsPath = [file fileSystemRepresentation];
	if (!fsPath) {
		NSLog(@"Failed to resolve .p12 path");
		return false;
	}
	NSString *passSafe = pass ?: @"";
	const char *cPass = [passSafe UTF8String] ?: "";

	BIO *bio = BIO_new_file(fsPath, "rb");
	if (!bio) {
		NSLog(@"Failed to open .p12 file: %s", fsPath);
		return false;
	}

	OSSL_PROVIDER_load(NULL, "default");
	OSSL_PROVIDER_load(NULL, "legacy");

	PKCS12 *p12 = d2i_PKCS12_bio(bio, NULL);
	BIO_free(bio);

	if (!p12) {
		NSLog(@"Failed to parse PKCS12");
		return false;
	}

	bool ok = false;
	// Empty password variants (OpenSSL treats NULL and "" differently across versions)
	if (PKCS12_verify_mac(p12, NULL, 0) || PKCS12_verify_mac(p12, "", 0)) {
		ok = true;
	} else if (PKCS12_verify_mac(p12, cPass, -1)) {
		ok = true;
	} else {
		// Some PKCS12 bags verify_mac flaky under OpenSSL 3; parse is the real check.
		EVP_PKEY *evpPKey = NULL;
		X509 *x509Cert = NULL;
		if (PKCS12_parse(p12, cPass, &evpPKey, &x509Cert, NULL) == 1 && evpPKey) {
			ok = true;
		} else if (cPass[0] != '\0' && PKCS12_parse(p12, "", &evpPKey, &x509Cert, NULL) == 1 && evpPKey) {
			ok = true;
		}
		if (evpPKey) EVP_PKEY_free(evpPKey);
		if (x509Cert) X509_free(x509Cert);
	}
	PKCS12_free(p12);
	return ok;
}

bool p12_matches_any_certificate(NSString *file, NSString *pass, NSArray<NSData *> *certificates) {
	if (file.length == 0 || certificates.count == 0) {
		return false;
	}

	const char *fsPath = [file fileSystemRepresentation];
	if (!fsPath) {
		return false;
	}
	NSString *passSafe = pass ?: @"";
	const char *cPass = [passSafe UTF8String] ?: "";

	BIO *bio = BIO_new_file(fsPath, "rb");
	if (!bio) {
		return false;
	}

	OSSL_PROVIDER_load(NULL, "default");
	OSSL_PROVIDER_load(NULL, "legacy");
	PKCS12 *p12 = d2i_PKCS12_bio(bio, NULL);
	BIO_free(bio);
	if (!p12) {
		return false;
	}

	EVP_PKEY *evpPKey = NULL;
	X509 *x509Cert = NULL;
	if (0 == PKCS12_parse(p12, cPass, &evpPKey, &x509Cert, NULL)) {
		// empty password fallback
		PKCS12_parse(p12, "", &evpPKey, &x509Cert, NULL);
	}
	PKCS12_free(p12);

	if (!evpPKey) {
		if (x509Cert) X509_free(x509Cert);
		return false;
	}

	bool matched = false;
	if (x509Cert && X509_check_private_key(x509Cert, evpPKey)) {
		matched = true;
	}

	if (!matched) {
		for (NSData *certData in certificates) {
			if (certData.length == 0) continue;
			BIO *bioCert = BIO_new_mem_buf(certData.bytes, (int)certData.length);
			if (!bioCert) continue;
			X509 *cand = d2i_X509_bio(bioCert, NULL);
			BIO_free(bioCert);
			if (!cand) continue;
			if (X509_check_private_key(cand, evpPKey)) {
				matched = true;
				X509_free(cand);
				break;
			}
			X509_free(cand);
		}
	}

	EVP_PKEY_free(evpPKey);
	if (x509Cert) X509_free(x509Cert);
	return matched;
}

namespace {

struct Bytes {
	const uint8_t *data = nullptr;
	size_t length = 0;

	bool contains(size_t offset, size_t count) const {
		return offset <= length && count <= length - offset;
	}

	// Callers bounds-check the containing structure before reading fields.
	uint32_t u32(size_t offset, bool little = false) const {
		uint32_t value = 0;
		for (size_t i = 0; i < 4; ++i) {
			value = (value << 8) | data[offset + (little ? 3 - i : i)];
		}
		return value;
	}

	uint64_t u64(size_t offset, bool little) const {
		return (uint64_t(u32(offset + (little ? 4 : 0), little)) << 32)
			| u32(offset + (little ? 0 : 4), little);
	}

	Bytes sub(size_t offset, size_t count) const { return {data + offset, count}; }
};

struct OpenSSLErrorScope {
	OpenSSLErrorScope() { ERR_clear_error(); }
	~OpenSSLErrorScope() { ERR_clear_error(); }
};

static void LoadSelfUpdateProviders() {
	// Keep provider references for process lifetime, as the signing library also uses this context.
	static OSSL_PROVIDER *const defaultProvider = OSSL_PROVIDER_load(nullptr, "default");
	static OSSL_PROVIDER *const legacyProvider = OSSL_PROVIDER_load(nullptr, "legacy");
	(void)defaultProvider;
	(void)legacyProvider;
}

using CMSPtr = unique_ptr<CMS_ContentInfo, decltype(&CMS_ContentInfo_free)>;
using BIOPtr = unique_ptr<BIO, decltype(&BIO_free)>;

static CMSPtr ParseCMS(Bytes der) {
	const unsigned char *cursor = der.data;
	CMSPtr cms(nullptr, CMS_ContentInfo_free);
	if (der.length == 0 || der.length > LONG_MAX) return cms;
	cms.reset(d2i_CMS_ContentInfo(nullptr, &cursor, long(der.length)));
	if (cursor != der.data + der.length || (cms && OBJ_obj2nid(CMS_get0_type(cms.get())) != NID_pkcs7_signed)) {
		cms.reset();
	}
	return cms;
}

static NSData *CertificateSHA256(X509 *certificate) {
	unsigned char digest[EVP_MAX_MD_SIZE];
	unsigned int length = 0;
	if (X509_digest(certificate, EVP_sha256(), digest, &length) != 1 || length != 32) return nil;
	return [NSData dataWithBytes:digest length:length];
}

// Match the single SignerInfo to its embedded cert, not to the order of the CMS certificate set.
static X509 *UniqueCMSSigner(CMS_ContentInfo *cms, STACK_OF(X509) *certs) {
	STACK_OF(CMS_SignerInfo) *infos = CMS_get0_SignerInfos(cms);
	if (!infos || sk_CMS_SignerInfo_num(infos) != 1 || !certs) return nullptr;
	CMS_SignerInfo *info = sk_CMS_SignerInfo_value(infos, 0);
	X509 *signer = nullptr;
	for (int i = 0; i < sk_X509_num(certs); ++i) {
		X509 *cert = sk_X509_value(certs, i);
		if (CMS_SignerInfo_cert_cmp(info, cert) != 0) continue;
		if (signer) return nullptr;
		signer = cert;
	}
	return signer;
}

struct FreeCertificates {
	void operator()(STACK_OF(X509) *certs) const { sk_X509_pop_free(certs, X509_free); }
};

static bool AppendSecurityCertificate(CFMutableArrayRef chain, X509 *certificate) {
	const int length = i2d_X509(certificate, nullptr);
	if (length <= 0) return false;
	vector<unsigned char> der(length);
	unsigned char *cursor = der.data();
	if (i2d_X509(certificate, &cursor) != length) return false;
	CFDataRef bytes = CFDataCreate(kCFAllocatorDefault, der.data(), length);
	if (!bytes) return false;
	SecCertificateRef cert = SecCertificateCreateWithData(kCFAllocatorDefault, bytes);
	CFRelease(bytes);
	if (!cert) return false;
	CFArrayAppendValue(chain, cert);
	CFRelease(cert);
	return true;
}

static bool IsAppleProvisioningSigner(CMS_ContentInfo *cms, X509 *signer, STACK_OF(X509) *certs) {
	// Apple's provisioning signer marker. A developer cert chained to Apple is not a profile signer.
	unique_ptr<ASN1_OBJECT, decltype(&ASN1_OBJECT_free)> marker(
		OBJ_txt2obj("1.2.840.113635.100.6.58", 1), ASN1_OBJECT_free);
	if (!marker || X509_get_ext_by_OBJ(signer, marker.get(), -1) < 0) return false;

	// The CMS signature (including this timestamp) has already been checked. Check the
	// chain as of signing so rotating Apple's signer does not prematurely expire profiles.
	CMS_SignerInfo *info = sk_CMS_SignerInfo_value(CMS_get0_SignerInfos(cms), 0);
	const int index = CMS_signed_get_attr_by_NID(info, NID_pkcs9_signingTime, -1);
	if (index < 0 || CMS_signed_get_attr_by_NID(info, NID_pkcs9_signingTime, index) >= 0) return false;
	X509_ATTRIBUTE *attribute = CMS_signed_get_attr(info, index);
	if (!attribute || X509_ATTRIBUTE_count(attribute) != 1) return false;
	ASN1_TYPE *value = X509_ATTRIBUTE_get0_type(attribute, 0);
	if (!value) return false;
	const ASN1_TIME *time = value->type == V_ASN1_UTCTIME ? value->value.utctime
		: value->type == V_ASN1_GENERALIZEDTIME ? value->value.generalizedtime : nullptr;
	struct tm utc{};
	if (!time || ASN1_TIME_to_tm(time, &utc) != 1) return false;
	const time_t seconds = timegm(&utc);
	if (seconds <= 0 || seconds > ::time(nullptr)) return false;

	unique_ptr<remove_pointer_t<CFMutableArrayRef>, decltype(&CFRelease)> chain(
		CFArrayCreateMutable(kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks), CFRelease);
	if (!chain || !AppendSecurityCertificate(chain.get(), signer)) return false;
	for (int i = 0; i < sk_X509_num(certs); ++i) {
		X509 *cert = sk_X509_value(certs, i);
		if (cert != signer && !AppendSecurityCertificate(chain.get(), cert)) return false;
	}

	unique_ptr<remove_pointer_t<SecPolicyRef>, decltype(&CFRelease)> policy(SecPolicyCreateBasicX509(), CFRelease);
	SecTrustRef rawTrust = nullptr;
	if (!policy || SecTrustCreateWithCertificates(chain.get(), policy.get(), &rawTrust) != errSecSuccess) return false;
	unique_ptr<remove_pointer_t<SecTrustRef>, decltype(&CFRelease)> trust(rawTrust, CFRelease);
	NSDate *signingDate = [NSDate dateWithTimeIntervalSince1970:seconds];
	if (SecTrustSetNetworkFetchAllowed(trust.get(), false) != errSecSuccess
		|| SecTrustSetVerifyDate(trust.get(), (__bridge CFDateRef)signingDate) != errSecSuccess
		|| !SecTrustEvaluateWithError(trust.get(), nullptr)) return false;

	if (@available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *)) {
		unique_ptr<remove_pointer_t<CFArrayRef>, decltype(&CFRelease)> verified(
			SecTrustCopyCertificateChain(trust.get()), CFRelease);
		if (!verified || CFArrayGetCount(verified.get()) < 2) return false;
		auto anchor = static_cast<SecCertificateRef>(const_cast<void *>(
			CFArrayGetValueAtIndex(verified.get(), CFArrayGetCount(verified.get()) - 1)));
		unique_ptr<remove_pointer_t<CFDataRef>, decltype(&CFRelease)> der(SecCertificateCopyData(anchor), CFRelease);
		if (!der) return false;
		unsigned char digest[EVP_MAX_MD_SIZE];
		unsigned int length = 0;
		if (EVP_Digest(CFDataGetBytePtr(der.get()), CFDataGetLength(der.get()), digest, &length,
			EVP_sha256(), nullptr) != 1 || length != 32) return false;
		static NSString *const roots[] = {
			@"b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024", // Apple Root CA
			@"c2b9b042dd57830e7d117dac55ac8ae19407d38e41d88f3215bc3a890444a050", // G2
			@"63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179"  // G3
		};
		char hex[65];
		constexpr char digits[] = "0123456789abcdef";
		for (unsigned int i = 0; i < length; ++i) {
			hex[i * 2] = digits[digest[i] >> 4];
			hex[i * 2 + 1] = digits[digest[i] & 15];
		}
		hex[64] = '\0';
		for (NSString *root : roots) {
			if (strcmp(hex, root.UTF8String) == 0) return true;
		}
	}
	return false;
}

static bool MatchesEntitlementSlot(Bytes directory, Bytes entitlements) {
	// CodeDirectory's slot -5 is the digest of the complete XML entitlement blob (header included).
	if (directory.length < 44 || directory.u32(0) != 0xfade0c02 || directory.u32(24) < 5
		|| (directory.u32(12) & 0x2) != 0) return false; // CS_ADHOC flag
	const size_t hashOffset = directory.u32(16);
	const size_t hashSize = directory.data[36];
	const size_t specialSlots = directory.u32(24);
	const EVP_MD *md = nullptr;
	switch (directory.data[37]) {
	case 1: if (hashSize == 20) md = EVP_sha1(); break;
	case 2: if (hashSize == 32) md = EVP_sha256(); break;
	case 3: if (hashSize == 20) md = EVP_sha256(); break;
	case 4: if (hashSize == 48) md = EVP_sha384(); break;
	}
	if (!md || hashOffset < 44 || hashOffset > directory.length
		|| specialSlots > (hashOffset - 44) / hashSize
		|| directory.u32(28) > (directory.length - hashOffset) / hashSize) return false;
	unsigned char digest[EVP_MAX_MD_SIZE];
	unsigned int length = 0;
	return EVP_Digest(entitlements.data, entitlements.length, digest, &length, md, nullptr) == 1
		&& length >= hashSize && CRYPTO_memcmp(directory.data + hashOffset - 5 * hashSize, digest, hashSize) == 0;
}

static NSDictionary<NSString *, NSData *> *ReadSignature(Bytes superblob) {
	if (!superblob.contains(0, 12) || superblob.u32(0) != 0xfade0cc0) return nil;
	const size_t length = superblob.u32(4);
	const size_t count = superblob.u32(8);
	if (length < 12 || length > superblob.length || count > (length - 12) / 8) return nil;
	superblob.length = length;

	Bytes directory, xml, cmsBlob;
	vector<pair<size_t, size_t>> ranges;
	set<uint32_t> slotTypes;
	for (size_t i = 0; i < count; ++i) {
		const size_t index = 12 + i * 8;
		const uint32_t type = superblob.u32(index);
		const size_t offset = superblob.u32(index + 4);
		if (!slotTypes.insert(type).second || offset < 12 + count * 8 || !superblob.contains(offset, 8)) return nil;
		const size_t blobLength = superblob.u32(offset + 4);
		if (blobLength < 8 || !superblob.contains(offset, blobLength)) return nil;
		ranges.emplace_back(offset, offset + blobLength);
		switch (type) {
		case 0: directory = superblob.sub(offset, blobLength); break;
		case 5: xml = superblob.sub(offset, blobLength); break;
		case 0x10000: cmsBlob = superblob.sub(offset, blobLength); break;
		}
	}
	sort(ranges.begin(), ranges.end());
	for (size_t i = 1; i < ranges.size(); ++i) {
		if (ranges[i].first < ranges[i - 1].second) return nil;
	}
	// Do not substitute provisioning entitlements or infer an identity for XML-less signatures.
	if (xml.length <= 8 || xml.u32(0) != 0xfade7171 || cmsBlob.length <= 8
		|| cmsBlob.u32(0) != 0xfade0b01 || directory.length > INT_MAX
		|| !MatchesEntitlementSlot(directory, xml)) return nil;

	CMSPtr cms = ParseCMS(cmsBlob.sub(8, cmsBlob.length - 8));
	if (!cms || CMS_is_detached(cms.get()) != 1) return nil;
	unique_ptr<STACK_OF(X509), FreeCertificates> certs(CMS_get1_certs(cms.get()));
	X509 *signer = UniqueCMSSigner(cms.get(), certs.get());
	if (!signer) return nil;
	BIOPtr detached(BIO_new_mem_buf(directory.data, int(directory.length)), BIO_free);
	// iOS has already validated the installed executable chain. Here, verify the signature binds
	// the leaf to this CodeDirectory, which in turn binds its entitlement slot.
	if (!detached || CMS_verify(cms.get(), nullptr, nullptr, detached.get(), nullptr,
		CMS_BINARY | CMS_NO_SIGNER_CERT_VERIFY) != 1) return nil;
	NSData *fingerprint = CertificateSHA256(signer);
	if (!fingerprint) return nil;
	return @{@"certificateSHA256": fingerprint,
		@"entitlements": [NSData dataWithBytes:xml.data + 8 length:xml.length - 8]};
}

static NSDictionary<NSString *, NSData *> *ReadNativeSlice(Bytes slice, uint32_t cpu, const uint32_t *subtype) {
	if (!slice.contains(0, 32)) return nil; // mach_header_64
	const uint32_t magic = slice.u32(0);
	const bool little = magic == 0xcffaedfe;
	if ((!little && magic != 0xfeedfacf) || slice.u32(4, little) != cpu
		|| (subtype && slice.u32(8, little) != *subtype) || slice.u32(12, little) != 2) return nil; // MH_EXECUTE

	const size_t commands = slice.u32(16, little);
	const size_t commandSize = slice.u32(20, little);
	if (!slice.contains(32, commandSize) || commands > commandSize / 8) return nil;
	const size_t end = 32 + commandSize;
	size_t offset = 32;
	Bytes signature;
	for (size_t i = 0; i < commands; ++i) {
		if (end - offset < 8) return nil;
		const uint32_t command = slice.u32(offset, little);
		const size_t size = slice.u32(offset + 4, little);
		if (size < 8 || size % 8 != 0 || size > end - offset) return nil;
		if (command == 0x1d) { // LC_CODE_SIGNATURE
			if (signature.data || size != 16) return nil;
			const size_t start = slice.u32(offset + 8, little);
			const size_t length = slice.u32(offset + 12, little);
			if (start < end || !slice.contains(start, length)) return nil;
			signature = slice.sub(start, length);
		}
		offset += size;
	}
	return offset == end && signature.data ? ReadSignature(signature) : nil;
}

} // namespace

NSArray<NSDictionary<NSString *, NSData *> *> *ksign_macho_signing_slots(NSData *executable) {
	OpenSSLErrorScope errors;
	LoadSelfUpdateProviders();
	const Bytes file{static_cast<const uint8_t *>(executable.bytes), executable.length};
	if (!file.contains(0, 8)) return nil;
#if defined(__arm64__)
	constexpr uint32_t nativeCPU = CPU_TYPE_ARM64;
#elif defined(__x86_64__)
	constexpr uint32_t nativeCPU = CPU_TYPE_X86_64;
#else
	return nil;
#endif
	const uint32_t magic = file.u32(0);
	const bool fat64 = magic == 0xcafebabf || magic == 0xbfbafeca;
	const bool little = magic == 0xbebafeca || magic == 0xbfbafeca;
	if (!fat64 && !little && magic != 0xcafebabe) {
		NSDictionary<NSString *, NSData *> *signature = ReadNativeSlice(file, nativeCPU, nullptr);
		return signature ? @[signature] : nil;
	}

	const size_t count = file.u32(4, little);
	const size_t entrySize = fat64 ? 32 : 20;
	if (count == 0 || count > (file.length - 8) / entrySize) return nil;
	const size_t tableEnd = 8 + count * entrySize;
	vector<pair<size_t, size_t>> ranges;
	vector<pair<Bytes, uint32_t>> nativeSlices;
	set<pair<uint32_t, uint32_t>> architectures;
	for (size_t i = 0; i < count; ++i) {
		const size_t entry = 8 + i * entrySize;
		const uint32_t cpu = file.u32(entry, little);
		const uint32_t subtype = file.u32(entry + 4, little);
		const uint64_t start = fat64 ? file.u64(entry + 8, little) : file.u32(entry + 8, little);
		const uint64_t length = fat64 ? file.u64(entry + 16, little) : file.u32(entry + 12, little);
		const uint32_t align = file.u32(entry + (fat64 ? 24 : 16), little);
		if (start < tableEnd || start > file.length || length == 0 || length > file.length - start
			|| align >= 64 || (start & ((uint64_t(1) << align) - 1)) != 0
			|| !architectures.emplace(cpu, subtype).second) return nil;
		ranges.emplace_back(size_t(start), size_t(start + length));
		if (cpu == nativeCPU) nativeSlices.emplace_back(file.sub(size_t(start), size_t(length)), subtype);
	}
	sort(ranges.begin(), ranges.end());
	for (size_t i = 1; i < ranges.size(); ++i) {
		if (ranges[i].first < ranges[i - 1].second) return nil;
	}
	if (nativeSlices.empty()) return nil;
	NSMutableArray<NSDictionary<NSString *, NSData *> *> *signatures = [NSMutableArray arrayWithCapacity:nativeSlices.size()];
	// Check every device-native subtype rather than guessing which arm64/arm64e slice a bundle will use.
	for (const auto &slice : nativeSlices) {
		NSDictionary<NSString *, NSData *> *signature = ReadNativeSlice(slice.first, nativeCPU, &slice.second);
		if (!signature) return nil;
		[signatures addObject:signature];
	}
	return signatures;
}

NSData *ksign_provisioning_plist(NSData *profile) {
	OpenSSLErrorScope errors;
	LoadSelfUpdateProviders();
	CMSPtr cms = ParseCMS({static_cast<const uint8_t *>(profile.bytes), profile.length});
	if (!cms || CMS_is_detached(cms.get()) != 0) return nil;
	unique_ptr<STACK_OF(X509), FreeCertificates> certs(CMS_get1_certs(cms.get()));
	X509 *signer = UniqueCMSSigner(cms.get(), certs.get());
	if (!signer) return nil;
	BIOPtr verified(BIO_new(BIO_s_mem()), BIO_free);
	if (!verified || CMS_verify(cms.get(), nullptr, nullptr, nullptr, verified.get(),
		CMS_BINARY | CMS_NO_SIGNER_CERT_VERIFY) != 1 || !IsAppleProvisioningSigner(cms.get(), signer, certs.get())) return nil;
	char *content = nullptr;
	const long length = BIO_get_mem_data(verified.get(), &content);
	return content && length > 0 ? [NSData dataWithBytes:content length:NSUInteger(length)] : nil;
}

NSData *ksign_p12_signer_sha256(NSData *p12Data, NSString *password) {
	OpenSSLErrorScope errors;
	LoadSelfUpdateProviders();
	const auto *bytes = static_cast<const unsigned char *>(p12Data.bytes);
	NSData *passwordUTF8 = [password dataUsingEncoding:NSUTF8StringEncoding];
	const char *pass = password.UTF8String;
	if (!bytes || p12Data.length == 0 || p12Data.length > LONG_MAX || !passwordUTF8 || !pass
		|| passwordUTF8.length > INT_MAX || strlen(pass) != passwordUTF8.length) return nil;
	const unsigned char *cursor = bytes;
	unique_ptr<PKCS12, decltype(&PKCS12_free)> p12(
		d2i_PKCS12(nullptr, &cursor, long(p12Data.length)), PKCS12_free);
	if (!p12 || cursor != bytes + p12Data.length || !PKCS12_mac_present(p12.get())) return nil;
	if (PKCS12_verify_mac(p12.get(), pass, int(passwordUTF8.length)) != 1) {
		if (passwordUTF8.length != 0 || PKCS12_verify_mac(p12.get(), nullptr, 0) != 1) return nil;
		pass = nullptr; // The two encodings are equivalent only for a supplied empty password.
	}

	EVP_PKEY *rawKey = nullptr;
	X509 *rawCert = nullptr;
	const int parsed = PKCS12_parse(p12.get(), pass, &rawKey, &rawCert, nullptr);
	unique_ptr<EVP_PKEY, decltype(&EVP_PKEY_free)> key(rawKey, EVP_PKEY_free);
	unique_ptr<X509, decltype(&X509_free)> cert(rawCert, X509_free);
	if (parsed != 1 || !key || !cert || X509_check_private_key(cert.get(), key.get()) != 1
		|| X509_cmp_current_time(X509_get0_notBefore(cert.get())) >= 0
		|| X509_cmp_current_time(X509_get0_notAfter(cert.get())) <= 0) return nil;
	return CertificateSHA256(cert.get());
}

// This is fucking bullshit IMO.
//
// In total, I probably wasted a total of 1.5 hours on this
// Feel free to increment the counter until someone finds a proper fix
//
// hours_wasted = 1.5
//
// TODO: FIX
void password_check_fix(NSString *path) {
	string strProvisionFile = [path cStringUsingEncoding:NSUTF8StringEncoding];
	string strProvisionData;
	ZFile::ReadFile(strProvisionFile.c_str(), strProvisionData);
	
	BIO *in = BIO_new(BIO_s_mem());
	OPENSSL_assert((size_t)BIO_write(in, strProvisionData.data(), (int)strProvisionData.size()) == strProvisionData.size());
	d2i_CMS_bio(in, NULL);
}

void password_check_fix_free(NSString *path) {
	string strProvisionFile = [path cStringUsingEncoding:NSUTF8StringEncoding];
	string strProvisionData;
	ZFile::ReadFile(strProvisionFile.c_str(), strProvisionData);
	
	BIO *in = BIO_new(BIO_s_mem());
	if (!in) return;
	
	if ((size_t)BIO_write(in, strProvisionData.data(), (int)strProvisionData.size()) != strProvisionData.size()) {
		BIO_free(in);
		return;
	}
	
	CMS_ContentInfo *cms = d2i_CMS_bio(in, NULL);
	if (cms) CMS_ContentInfo_free(cms);
	// free my boy
	BIO_free(in);
}
