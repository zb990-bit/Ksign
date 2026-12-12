import CoreData
import CoreFoundation
import CryptoKit
import Foundation
import ZsignC

/// 已安装可玩签的签名身份：包名与签名证书的 SHA-256。
struct SelfUpdateIdentity: Encodable {
	let bundleID: String
	let certificateSHA256: String

	enum CodingKeys: String, CodingKey {
		case bundleID = "bundle_id"
		case certificateSHA256 = "certificate_sha256"
	}
}

/// 上传给 KYQ 的材料：与 KYQ 兑换签名相同，一份 P12、一份描述文件和证书密码。
struct SelfUpdateSigningMaterial {
	let identity: SelfUpdateIdentity
	let p12URL: URL
	let profileURL: URL
	let password: String
}

@MainActor
enum SelfUpdateSigningIdentity {
	private static let productID = "cn.kyzsalist.PlayableSign"

	/// 在本地证书管理里找到与当前已安装可玩签签名证书一致的 P12，并配上有效的描述文件。
	static func resolve(udid: String) throws -> SelfUpdateSigningMaterial {
		guard Bundle.main.bundleIdentifier == productID, let signer = installedFingerprint() else {
			throw Failure.installedApp
		}
		let identity = SelfUpdateIdentity(
			bundleID: productID,
			certificateSHA256: signer.map { String(format: "%02x", $0) }.joined()
		)

		let request = NSFetchRequest<CertificatePair>(entityName: "CertificatePair")
		guard let records = try? Storage.shared.context.fetch(request) else { throw Failure.localStorage }
		// 优先最近导入的证书，并用稳定的次序处理旧记录。
		let ordered = records.sorted {
			let left = $0.date ?? .distantPast
			let right = $1.date ?? .distantPast
			if left != right { return left > right }
			if $0.uuid != $1.uuid { return ($0.uuid ?? "") < ($1.uuid ?? "") }
			return $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
		}

		let now = Date()
		let device = udid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
		var foundKey = false
		for record in ordered where !record.revoked {
			let files = record.uuid.map(certificateFiles) ?? []
			guard let key = files.filter({ $0.pathExtension.lowercased() == "p12" }).first(where: { url in
				guard let data = readLocalFile(url, limit: 512 * 1024) else { return false }
				return ksign_p12_signer_sha256(data, record.password ?? "") == signer
			}) else { continue }
			foundKey = true
			if let profile = files.filter({ $0.pathExtension.lowercased() == "mobileprovision" })
				.first(where: { isUsableProfile($0, now: now, udid: device, signer: signer) }) {
				return SelfUpdateSigningMaterial(
					identity: identity, p12URL: key, profileURL: profile, password: record.password ?? ""
				)
			}
		}
		throw foundKey ? Failure.profile : Failure.matchingKey
	}

	/// 仅用于显示：不读取本地 P12，也不判断是否可以更新。
	nonisolated static func hasInstalledSigningCertificate() -> Bool {
		installedFingerprint() != nil
	}

	/// 当前安装包主程序的签名证书 SHA-256；各架构必须一致。
	private nonisolated static func installedFingerprint() -> Data? {
		guard let executableName = Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
		      let executable = Bundle.main.executableURL, executable.lastPathComponent == executableName,
		      let properties = try? executable.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
		      properties.isRegularFile == true, properties.isSymbolicLink == false,
		      let binary = try? Data(contentsOf: executable, options: .mappedIfSafe),
		      let slices = ksign_macho_signing_slots(binary), !slices.isEmpty,
		      let fingerprint = slices.first?["certificateSHA256"], fingerprint.count == 32,
		      slices.allSatisfy({ $0["certificateSHA256"] == fingerprint }) else { return nil }
		return fingerprint
	}

	/// 描述文件有效：未过期、授权该证书，并允许此设备（或为全设备分发）。
	private nonisolated static func isUsableProfile(_ url: URL, now: Date, udid: String, signer: Data) -> Bool {
		guard let profileData = readLocalFile(url, limit: 2 * 1024 * 1024),
		      let plistData = ksign_provisioning_plist(profileData),
		      let plist = propertyList(plistData),
		      let creation = plist["CreationDate"] as? Date, creation <= now,
		      let expiration = plist["ExpirationDate"] as? Date, now < expiration,
		      let certificates = plist["DeveloperCertificates"] as? [Data],
		      certificates.contains(where: { Data(SHA256.hash(data: $0)) == signer }) else { return false }
		if let all = plist["ProvisionsAllDevices"] as? Bool, all { return true }
		guard let devices = plist["ProvisionedDevices"] as? [String] else { return false }
		return devices.contains { $0.uppercased() == udid }
	}

	private nonisolated static func certificateFiles(_ uuid: String) -> [URL] {
		guard UUID(uuidString: uuid) != nil else { return [] }
		let files = FileManager.default
		var roots = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)
			.map { $0.appendingPathComponent("Certificates", isDirectory: true) }
		if let documents = files.urls(for: .documentDirectory, in: .userDomainMask).first {
			// 旧版本可能把记录留在 Documents 下，即使 Application Support 已可用。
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

	private nonisolated static func propertyList(_ data: Data) -> [String: Any]? {
		var format = PropertyListSerialization.PropertyListFormat.xml
		guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format)
		else { return nil }
		return plist as? [String: Any]
	}

	private enum Failure: LocalizedError {
		case installedApp, localStorage, matchingKey, profile

		var errorDescription: String? {
			switch self {
			case .installedApp: return String(localized: "无法读取当前可玩签安装包的实际签名，不能安全地覆盖更新。")
			case .localStorage: return String(localized: "无法读取本地证书记录。")
			case .matchingKey: return String(localized: "本地没有与当前安装签名一致且密码正确的有效 P12 证书。")
			case .profile: return String(localized: "本地没有包含此设备且仍在有效期内的描述文件。")
			}
		}
	}
}
