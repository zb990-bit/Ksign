"""Offline signing-identity fixture checks using Xcode, Node (OpenSSL 3), and an OpenSSL CLI.

Set NODE_HEADERS and OPENSSL if they are outside the default locations.
Optional positional paths check a real Apple-signed profile and a signed native executable.
"""

import hashlib
import os
from pathlib import Path
import platform
import plistlib
import struct
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[3]
NODE_HEADERS = os.environ.get("NODE_HEADERS", "/usr/local/include/node")
OPENSSL = os.environ.get("OPENSSL", "/usr/local/opt/openssl@1.1/bin/openssl")
CPU = {"x86_64": 0x01000007, "arm64": 0x0100000C}[platform.machine()]
CPU_SUBTYPE = 3 if CPU == 0x01000007 else 0


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def big(*values):
    return struct.pack(">" + "I" * len(values), *values)


def blob(magic, data):
    return big(magic, len(data) + 8) + data


def mach_o(directory, xml, cms, subtype=CPU_SUBTYPE):
    slots = [directory, xml, blob(0xFADE0B01, cms)]
    index = b""
    offset = 12 + 8 * len(slots)
    for kind, data in zip((0, 5, 0x10000), slots):
        index += big(kind, offset)
        offset += len(data)
    signature = blob(0xFADE0CC0, big(len(slots)) + index + b"".join(slots))
    return struct.pack(
        "<12I", 0xFEEDFACF, CPU, subtype, 2, 1, 16, 0, 0, 0x1D, 16, 48, len(signature)
    ) + signature


def swift_typecheck(tmp):
    module = tmp / "module.modulemap"
    module.write_text(f'module ZsignC {{ header "{ROOT}/Zsign/swift/utils.hpp" export * }}\n')
    mocks = tmp / "StorageMocks.swift"
    mocks.write_text("""
import CoreData
@objc(CertificatePair) final class CertificatePair: NSManagedObject {
    @NSManaged var date: Date?
    @NSManaged var uuid: String?
    @NSManaged var password: String?
    @NSManaged var revoked: Bool
}
final class Storage {
    static let shared = Storage()
    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
}
""")
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    run("xcrun", "swiftc", "-typecheck", "-warnings-as-errors", "-target", "arm64-apple-ios16.0", "-sdk", sdk, "-I", str(tmp),
        ROOT / "Ksign/Utilities/SelfUpdateSigningIdentity.swift", mocks)


def main(tmp, apple_profile, signed_executable):
    swift_typecheck(tmp)
    for name in ("selected", "unrelated"):
        run(OPENSSL, "req", "-new", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2",
            "-subj", f"/CN={name}", "-keyout", f"{name}.key", "-out", f"{name}.pem", cwd=tmp,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    cert_der = subprocess.check_output([OPENSSL, "x509", "-in", "selected.pem", "-outform", "DER"], cwd=tmp)
    for filename, password in (("locked.p12", "secret"), ("empty.p12", "")):
        run(OPENSSL, "pkcs12", "-export", "-inkey", "selected.key", "-in", "selected.pem",
            "-out", filename, "-passout", f"pass:{password}", cwd=tmp)
    plist = plistlib.dumps({"application-identifier": "TEAMID.example.application"})
    xml = blob(0xFADE7171, plist)
    directory = (big(0xFADE0C02, 44 + 5 * 32, 0x20001, 0, 44 + 5 * 32, 0, 5, 0, 0)
                 + bytes((32, 2, 0, 12)) + big(0) + hashlib.sha256(xml).digest() + bytes(4 * 32))
    (tmp / "directory").write_bytes(directory)
    cms_command = [OPENSSL, "cms", "-sign", "-binary", "-outform", "DER", "-signer", "selected.pem",
                   "-inkey", "selected.key", "-certfile", "unrelated.pem"]
    cms = subprocess.check_output([*cms_command, "-in", "directory"], cwd=tmp)
    (tmp / "profile.plist").write_bytes(plist)
    run(*cms_command, "-nodetach", "-in", "profile.plist", "-out", "untrusted.mobileprovision", cwd=tmp)
    thin = mach_o(directory, xml, cms)
    (tmp / "thin").write_bytes(thin)
    (tmp / "tampered").write_bytes(mach_o(directory, xml.replace(b"TEAMID", b"OTHERX"), cms))
    (tmp / "unbound").write_bytes(mach_o(directory[:43] + b"\x01" + directory[44:], xml, cms))
    (tmp / "fat32").write_bytes(big(0xCAFEBABE, 1, CPU, CPU_SUBTYPE, 32, len(thin), 3) + bytes(4) + thin)
    (tmp / "fat64").write_bytes(
        big(0xCAFEBABF, 1) + struct.pack(">IIQQII", CPU, CPU_SUBTYPE, 40, len(thin), 3, 0) + thin
    )
    second_subtype = CPU_SUBTYPE + 1
    (tmp / "multi").write_bytes(
        big(0xCAFEBABE, 2, CPU, CPU_SUBTYPE, 48, len(thin), 0,
            CPU, second_subtype, 48 + len(thin), len(thin), 0)
        + thin + mach_o(directory, xml, cms, second_subtype)
    )
    (tmp / "overrun").write_bytes(
        big(0xCAFEBABF, 1) + struct.pack(">IIQQII", CPU, CPU_SUBTYPE, 40, (1 << 64) - 1, 3, 0) + thin
    )

    driver = tmp / "driver.mm"
    driver.write_text("""
#include <node_api.h>
#include "utils.hpp"
#include "common.h"
bool ZFile::ReadFile(const char *, string &) { return false; } // legacy callback not used here
static NSData *read(NSString *name) { return [NSData dataWithContentsOfFile:name]; }
static void check(bool valid, const char *description) {
    if (!valid) { fprintf(stderr, "%s\\n", description); abort(); }
}
static napi_value Initialize(napi_env env, napi_value exports) {
    @autoreleasepool {
        NSData *expected = read(@"fingerprint");
        for (NSString *name in @[@"thin", @"fat32", @"fat64"]) {
            auto slices = ksign_macho_signing_slots(read(name));
            check(slices.count == 1, "read one native signature");
            check([slices.firstObject[@"certificateSHA256"] isEqualToData:expected], "extract actual CMS signer");
            check([slices.firstObject[@"entitlements"] isEqualToData:read(@"profile.plist")], "extract bound XML");
        }
        check(ksign_macho_signing_slots(read(@"multi")).count == 2, "inspect every native slice");
        for (NSString *name in @[@"tampered", @"unbound", @"overrun"]) {
            check(ksign_macho_signing_slots(read(name)) == nil, "reject malformed signature");
        }
        NSData *locked = read(@"locked.p12");
        NSData *empty = read(@"empty.p12");
        check([ksign_p12_signer_sha256(locked, @"secret") isEqualToData:expected], "allow exact P12 password");
        check([ksign_p12_signer_sha256(empty, @"") isEqualToData:expected], "allow truly empty P12 password");
        check(ksign_p12_signer_sha256(locked, @"") == nil, "reject missing P12 password");
        check(ksign_p12_signer_sha256(empty, @"secret") == nil, "reject empty fallback for nonempty input");
        NSMutableData *extended = [locked mutableCopy];
        [extended appendBytes:"\\x00" length:1];
        check(ksign_p12_signer_sha256(extended, @"secret") == nil, "reject trailing P12 contents");
        check(ksign_provisioning_plist(read(@"untrusted.mobileprovision")) == nil, "reject a non-Apple CMS");
        const char *apple = getenv("APPLE_PROFILE_FIXTURE");
        if (apple) {
            check(ksign_provisioning_plist(read([NSString stringWithUTF8String:apple])) != nil,
                  "accept an Apple-authenticated CMS");
        }
        const char *executable = getenv("EXECUTABLE_FIXTURE");
        if (executable) {
            check(ksign_macho_signing_slots(read([NSString stringWithUTF8String:executable])).count != 0,
                  "read a real signed native executable");
        }
    }
    return exports;
}
NAPI_MODULE(identity, Initialize)
""")
    (tmp / "fingerprint").write_bytes(hashlib.sha256(cert_der).digest())
    run("xcrun", "clang++", "-std=c++17", "-Werror", "-fobjc-arc", "-bundle", "-undefined", "dynamic_lookup",
        "-framework", "Foundation", "-framework", "Security", "-I", NODE_HEADERS,
        "-I", ROOT / "Zsign/swift", "-I", ROOT / "Zsign/src/common",
        ROOT / "Zsign/swift/utils.mm", driver, "-o", tmp / "identity.node")
    env = dict(os.environ)
    if apple_profile:
        env["APPLE_PROFILE_FIXTURE"] = str(apple_profile)
    if signed_executable:
        env["EXECUTABLE_FIXTURE"] = str(signed_executable)
    run("node", "-e", "require('./identity.node')", cwd=tmp, env=env)
    print("Signing-identity fixture checks passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as work:
        fixtures = [Path(path).resolve() for path in sys.argv[1:3]]
        main(Path(work), *(fixtures + [None] * (2 - len(fixtures))))
