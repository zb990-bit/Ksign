import CoreData
import CoreFoundation
import CryptoKit
import Foundation
import ZsignC

struct SelfUpdateIdentity: Encodable {
	let bundleID: String
	let applicationID: String
	let teamID: String
	let certificateSHA256: String
	let appGroups: [String]
	let keychainGroups: [String]
	let extensions: [ExtensionIdentity]

	enum CodingKeys: String, CodingKey {
		case bundleID = "bundle_id"
		case applicationID = "application_id"
		case teamID = "team_id"
		case certificateSHA256 = "certificate_sha256"
		case appGroups = "app_groups"
		case keychainGroups = "keychain_groups"
		case extensions
	}

	struct ExtensionIdentity: Encodable, Equatable {
		let bundleID: String
		let applicationID: String
		let teamID: String
		let certificateSHA256: String
		let appGroups: [String]
		let keychainGroups: [String]

		enum CodingKeys: String, CodingKey {
			case bundleID = "bundle_id"
			case applicationID = "application_id"
			case teamID = "team_id"
			case certificateSHA256 = "certificate_sha256"
			case appGroups = "app_groups"
			case keychainGroups = "keychain_groups"
		}
	}
}

struct SelfUpdateSigningMaterial {
	let identity: SelfUpdateIdentity
	let p12URL: URL
	let profileURL: URL
	let password: String
	let extensionProfileURL: URL?
}

@MainActor
enum SelfUpdateSigningIdentity {
	private static let productID = "cn.kyzsalist.PlayableSign"
	private static let sharedGroup = "group." + productID

	static func resolve(udid: String) throws -> SelfUpdateSigningMaterial {
		guard let main = signedBundle(Bundle.main), main.value.bundleID == productID,
		      !main.allowsDebugging, main.value.appGroups.contains(sharedGroup) else {
			throw Failure.installedApp
		}
		let (share, installedShareProfile) = try signedShareExtension(of: Bundle.main, matching: main)
		let identity = SelfUpdateIdentity(
			bundleID: main.value.bundleID,
			applicationID: main.value.applicationID,
			teamID: main.value.teamID,
			certificateSHA256: main.value.certificateSHA256,
			appGroups: main.value.appGroups,
			keychainGroups: main.value.keychainGroups,
			extensions: [share.value]
		)

		let request = NSFetchRequest<CertificatePair>(entityName: "CertificatePair")
		guard let records = try? Storage.shared.context.fetch(request) else { throw Failure.localStorage }
		// Prefer the most recently imported record, with stable tie-breakers for legacy records.
		let ordered = records.sorted {
			let left = $0.date ?? .distantPast
			let right = $1.date ?? .distantPast
			if left != right { return left > right }
			if $0.uuid != $1.uuid { return ($0.uuid ?? "") < ($1.uuid ?? "") }
			return $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
		}

		let now = Date()
		let registeredDevice = udid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
		let inventory = ordered.map { record -> LocalRecord in
			let files = record.uuid.map(certificateFiles) ?? []
			let profiles = files.filter { $0.pathExtension.lowercased() == "mobileprovision" }
				.compactMap { Profile(url: $0, now: now, udid: registeredDevice, signer: main.fingerprint) }
			return LocalRecord(
				password: record.password ?? "",
				revoked: record.revoked,
				p12Files: files.filter { $0.pathExtension.lowercased() == "p12" },
				profiles: profiles
			)
		}
		// A profile from any record can provision the extension, but it must authorize the
		// exact same installed leaf. Its paired P12/password are never used for the update.
		let fallbackShareProfile = inventory.lazy.flatMap(\.profiles).first { $0.authorizes(share) }
			?? Profile(url: installedShareProfile, now: now, udid: registeredDevice, signer: main.fingerprint)
				.flatMap { $0.authorizes(share) ? $0 : nil }
		var foundKey = false
		var foundMainProfile = false
		for record in inventory where !record.revoked {
			guard let key = record.p12Files.first(where: { url in
				guard let data = readLocalFile(url, limit: 512 * 1024) else { return false }
				return ksign_p12_signer_sha256(data, record.password) == main.fingerprint
			}) else { continue }
			foundKey = true
			let mainProfiles = record.profiles.filter { $0.authorizes(main) }
			guard !mainProfiles.isEmpty else { continue }
			foundMainProfile = true
			if let profile = mainProfiles.first, let fallbackShareProfile {
				return SelfUpdateSigningMaterial(
					identity: identity, p12URL: key, profileURL: profile.url,
					password: record.password, extensionProfileURL: fallbackShareProfile.url
				)
			}
		}
		if !foundKey { throw Failure.matchingKey }
		if !foundMainProfile { throw Failure.mainProfile }
		throw Failure.shareProfile
	}

	private struct LocalRecord {
		let password: String
		let revoked: Bool
		let p12Files: [URL]
		let profiles: [Profile]
	}

	private struct SignedBundle: Equatable {
		let value: SelfUpdateIdentity.ExtensionIdentity
		let fingerprint: Data
		let applicationPrefix: String
		let allowsDebugging: Bool
	}

	private static func signedShareExtension(
		of app: Bundle, matching main: SignedBundle
	) throws -> (SignedBundle, embeddedProfileURL: URL) {
		guard let pluginsURL = app.builtInPlugInsURL,
			  let entries = try? FileManager.default.contentsOfDirectory(
				at: pluginsURL, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey]
			  ) else { throw Failure.installedExtension }
		let extensions = entries.filter { $0.pathExtension.lowercased() == "appex" }
		// This app ships one sharing extension, and the signing request can carry only one
		// separate extension profile. Never silently omit an unexpected or unreadable .appex.
		guard extensions.count == 1, let url = extensions.first, url.lastPathComponent == "ShareExtension.appex",
			  let properties = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
			  properties.isDirectory == true, properties.isSymbolicLink == false,
			  let bundle = Bundle(url: url), bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "XPC!",
			  let config = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
			  config["NSExtensionPointIdentifier"] as? String == "com.apple.share-services",
			  let share = signedBundle(bundle),
			  share.value.bundleID == main.value.bundleID + ".ShareExtension",
			  share.value.teamID == main.value.teamID,
			  share.value.appGroups.contains(sharedGroup), !share.allowsDebugging,
			  share.fingerprint == main.fingerprint else { throw Failure.installedExtension }
		return (share, url.appendingPathComponent("embedded.mobileprovision"))
	}

	/// Display-only check; does not read local P12 files or determine update eligibility.
	nonisolated static func hasInstalledSigningCertificate() -> Bool {
		guard let slices = signingSlots(for: Bundle.main),
		      let fingerprint = slices.first?["certificateSHA256"], fingerprint.count == 32
		else { return false }
		return slices.allSatisfy { $0["certificateSHA256"] == fingerprint }
	}

	private nonisolated static func signingSlots(for bundle: Bundle) -> [[String: Data]]? {
		guard let executableName = bundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
			  let executable = bundle.executableURL, executable.lastPathComponent == executableName,
			  let properties = try? executable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
			  properties.isRegularFile == true, properties.isSymbolicLink == false,
			  let binary = try? Data(contentsOf: executable, options: .mappedIfSafe),
			  let slices = ksign_macho_signing_slots(binary), !slices.isEmpty else { return nil }
		return slices
	}

	private static func signedBundle(_ bundle: Bundle) -> SignedBundle? {
		guard let bundleID = bundle.bundleIdentifier, isIdentifier(bundleID),
		      let slices = signingSlots(for: bundle) else { return nil }
		var identity: SignedBundle?
		for slice in slices {
			guard let fingerprint = slice["certificateSHA256"], fingerprint.count == 32,
				  let xml = slice["entitlements"], let entitlements = propertyList(xml, xmlOnly: true),
				  let applicationID = entitlements["application-identifier"] as? String,
				  let team = entitlements["com.apple.developer.team-identifier"] as? String, isPrefix(team),
				  let separator = applicationID.firstIndex(of: "."),
				  String(applicationID[applicationID.index(after: separator)...]) == bundleID,
				  let appGroups = identifierList(entitlements, key: "com.apple.security.application-groups"),
				  let keychainGroups = identifierList(entitlements, key: "keychain-access-groups"),
				  let allowsDebugging = boolean(entitlements, key: "get-task-allow") else { return nil }
			let prefix = String(applicationID[..<separator])
			guard isPrefix(prefix) else { return nil }
			let signed = SignedBundle(
				value: .init(
					bundleID: bundleID, applicationID: applicationID, teamID: team,
					certificateSHA256: fingerprint.map { String(format: "%02x", $0) }.joined(),
					appGroups: Set(appGroups).sorted(), keychainGroups: Set(keychainGroups).sorted()
				),
				fingerprint: fingerprint, applicationPrefix: prefix, allowsDebugging: allowsDebugging
			)
			if let identity, identity != signed { return nil }
			identity = signed
		}
		return identity
	}

	private struct Profile {
		let url: URL
		let teams: [String]
		let applicationPrefixes: [String]
		let applicationPattern: String
		let entitlementTeam: String
		let appGroups: Set<String>
		let keychainPatterns: [String]
		let allowsDebugging: Bool

		init?(url: URL, now: Date, udid: String, signer: Data) {
			guard let profileData = readLocalFile(url, limit: 2 * 1024 * 1024),
				  let plistData = ksign_provisioning_plist(profileData),
				  let plist = propertyList(plistData),
				  let creation = plist["CreationDate"] as? Date, creation <= now,
				  let expiration = plist["ExpirationDate"] as? Date, now < expiration,
				  let platforms = plist["Platform"] as? [String], platforms.contains("iOS"),
				  let allDevices = boolean(plist, key: "ProvisionsAllDevices"),
				  let authorized = plist["DeveloperCertificates"] as? [Data],
				  authorized.contains(where: { Data(SHA256.hash(data: $0)) == signer }),
				  let teams = plist["TeamIdentifier"] as? [String], !teams.isEmpty, teams.allSatisfy(isPrefix),
				  let prefixes = plist["ApplicationIdentifierPrefix"] as? [String],
				  !prefixes.isEmpty, prefixes.allSatisfy(isPrefix),
				  let entitlements = plist["Entitlements"] as? [String: Any],
				  let entitlementTeam = entitlements["com.apple.developer.team-identifier"] as? String,
				  teams.contains(entitlementTeam),
				  let appPattern = entitlements["application-identifier"] as? String, isProfilePattern(appPattern),
				  let groups = identifierList(entitlements, key: "com.apple.security.application-groups"),
				  let keychain = identifierList(entitlements, key: "keychain-access-groups", allowsWildcard: true),
				  let allowsDebugging = boolean(entitlements, key: "get-task-allow") else { return nil }
			// This rollout only publishes packages restricted to this device.
			guard !allDevices, !allowsDebugging, !udid.isEmpty,
			      let devices = plist["ProvisionedDevices"] as? [String],
			      devices.count == 1, devices.first?.uppercased() == udid else { return nil }
			self.url = url
			self.teams = teams
			applicationPrefixes = prefixes
			applicationPattern = appPattern
			self.entitlementTeam = entitlementTeam
			appGroups = Set(groups)
			keychainPatterns = keychain
			self.allowsDebugging = allowsDebugging
		}

		func authorizes(_ signed: SignedBundle) -> Bool {
			let value = signed.value
			return entitlementTeam == value.teamID && teams.contains(value.teamID)
				&& applicationPrefixes.contains(signed.applicationPrefix)
				&& applicationPattern == value.applicationID
				&& value.appGroups.allSatisfy(appGroups.contains)
				&& value.keychainGroups.allSatisfy { group in
					keychainPatterns.contains { SelfUpdateSigningIdentity.matches($0, group) }
				}
				&& (!signed.allowsDebugging || allowsDebugging)
		}
	}

	private nonisolated static func certificateFiles(_ uuid: String) -> [URL] {
		guard UUID(uuidString: uuid) != nil else { return [] }
		let files = FileManager.default
		var roots = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)
			.map { $0.appendingPathComponent("Certificates", isDirectory: true) }
		if let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first {
			// Earlier versions could leave records under Documents even after Application Support became available.
			roots.append(documents.appendingPathComponent("Certificates", isDirectory: true))
			roots.append(documents.appendingPathComponent("Feather", isDirectory: true)
				.appendingPathComponent("Certificates", isDirectory: true))
		}
		return roots.flatMap { root in
			let directory = root.appendingPathComponent(uuid, isDirectory: true)
			return (try? files.contentsOfDirectory(
				at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
				options: [.skipsHiddenFiles]
			))?.sorted { $0.lastPathComponent < $1.lastPathComponent } ?? []
		}
	}

	private nonisolated static func readLocalFile(_ url: URL, limit: Int) -> Data? {
		guard let properties = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
			  properties.isRegularFile == true, properties.isSymbolicLink == false,
			  let size = properties.fileSize, size > 0, size <= limit,
			  let data = try? Data(contentsOf: url), data.count == size else { return nil }
		return data
	}

	private nonisolated static func propertyList(_ data: Data, xmlOnly: Bool = false) -> [String: Any]? {
		var format = PropertyListSerialization.PropertyListFormat.xml
		guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
			  !xmlOnly || format == .xml else { return nil }
		return plist as? [String: Any]
	}

	private nonisolated static func boolean(_ plist: [String: Any], key: String) -> Bool? {
		guard let value = plist[key] else { return false }
		guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
		return number.boolValue
	}

	private nonisolated static func identifierList(
		_ plist: [String: Any], key: String, allowsWildcard: Bool = false
	) -> [String]? {
		guard let value = plist[key] else { return [] }
		guard let values = value as? [String],
			  values.allSatisfy(allowsWildcard ? isProfilePattern : isIdentifier) else { return nil }
		return values
	}

	private nonisolated static func isPrefix(_ value: String) -> Bool {
		!value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
	}

	private nonisolated static func isIdentifier(_ value: String) -> Bool {
		!value.isEmpty && !value.hasPrefix(".") && !value.hasSuffix(".") && !value.contains("..")
			&& value.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
				(97...122).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }
	}

	private nonisolated static func isProfilePattern(_ value: String) -> Bool {
		value.hasSuffix(".*") ? isIdentifier(String(value.dropLast(2))) : isIdentifier(value)
	}

	private nonisolated static func matches(_ pattern: String, _ identifier: String) -> Bool {
		// Only the final component can be a wildcard. Keep the dot so TEAM.foo.* cannot match TEAM.foobar.
		pattern.hasSuffix(".*") ? identifier.hasPrefix(String(pattern.dropLast())) : pattern == identifier
	}

	private enum Failure: LocalizedError {
		case installedApp, installedExtension, localStorage, matchingKey, mainProfile, shareProfile

		var errorDescription: String? {
			switch self {
			case .installedApp: return String(localized: "无法读取当前可玩签安装包的实际签名，不能安全地覆盖更新。")
			case .installedExtension: return String(localized: "无法确认当前分享扩展的签名，不能安全地覆盖更新。")
			case .localStorage: return String(localized: "无法读取本地证书记录。")
			case .matchingKey: return String(localized: "本地没有与当前安装签名一致且密码正确的有效 P12 证书。")
			case .mainProfile: return String(localized: "本地没有授权当前应用、证书及此设备的有效描述文件。")
			case .shareProfile: return String(localized: "本地没有授权当前分享扩展及其权限的有效描述文件。")
			}
		}
	}
}
