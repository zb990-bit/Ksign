import Foundation
import Security

struct SelfUpdateAPIError: LocalizedError {
	let code: String

	var errorDescription: String? {
		switch code.lowercased() {
		case "credential_required", "unauthorized", "invalid_token", "forbidden":
			return "无法验证设备更新凭证，请确认或重新输入 KYQ 发放的凭证。"
		case "disabled", "unavailable", "release_unavailable", "not_found":
			return "KYQ 自更新暂不可用，可使用原下载入口。"
		case "no_update":
			return "KYQ 当前没有比已安装版本更新的发布包。"
		case "device_blocked", "device_expired", "device_denied":
			return "此设备当前不能使用 KYQ 自更新。"
		case "certificate_mismatch", "invalid_certificate", "identity_invalid", "invalid_profile",
		     "profile_mismatch", "profile_trust_failed", "extension_profile_required", "identity_mismatch",
		     "unsupported_identity", "unsupported_profile", "output_invalid":
			return "证书、描述文件或扩展权限与当前安装不兼容，未开始覆盖安装。"
		case "pending", "busy", "rate_limited":
			return "更新任务尚未完成，请稍后点击继续查询。"
		case "unknown_upload_result":
			return "暂未确认签名任务结果。可继续查询，不会自动重复上传证书。"
		case "expired", "upload_expired", "invalid_upload_token", "download_expired", "release_changed":
			return "本次更新授权已失效，请重新确认更新。"
		case "local_save":
			return "无法保存本地数据，未开始覆盖安装。"
		case "invalid_manifest", "cannot_open":
			return "系统未能打开 KYQ 安装清单，请稍后重试。"
		default:
			return "KYQ 未能准备可安装的更新包，当前可玩签和本地数据未改动。"
		}
	}
}

enum SelfUpdateRelease {
	static func newer(version: String, build: String, thanVersion: String, thanBuild: String) -> Bool {
		guard let versionOrder = compare(version, thanVersion),
		      let buildOrder = compare(build, thanBuild) else { return false }
		if versionOrder != 0 { return versionOrder > 0 }
		return buildOrder > 0
	}

	static func reached(version: String, build: String, targetVersion: String, targetBuild: String) -> Bool {
		guard let versionOrder = compare(version, targetVersion),
		      let buildOrder = compare(build, targetBuild) else { return false }
		if versionOrder != 0 { return versionOrder > 0 }
		return buildOrder >= 0
	}

	private static func compare(_ lhs: String, _ rhs: String) -> Int? {
		func parse(_ value: String) -> [Int]? {
			let parts = value.split(separator: ".", omittingEmptySubsequences: false)
			guard (1...3).contains(parts.count),
			      parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
			      parts.allSatisfy({ Int($0) != nil }) else { return nil }
			return parts.compactMap { Int($0) }
		}
		guard let a = parse(lhs), let b = parse(rhs) else { return nil }
		for i in 0..<max(a.count, b.count) {
			let l = i < a.count ? a[i] : 0
			let r = i < b.count ? b[i] : 0
			if l != r { return l > r ? 1 : -1 }
		}
		return 0
	}
}

enum SelfUpdateCredential {
	private static var query: [String: Any] {
		[kSecClass as String: kSecClassGenericPassword,
		 kSecAttrService as String: "com.kyq.playablesign.self-update",
		 kSecAttrAccount as String: "device"]
	}

	static func read() -> String? {
		var lookup = query
		lookup[kSecReturnData as String] = true
		lookup[kSecMatchLimit as String] = kSecMatchLimitOne
		var result: CFTypeRef?
		guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
		      let data = result as? Data else { return nil }
		return String(data: data, encoding: .utf8)
	}

	static func store(_ credential: String) throws {
		let data = Data(credential.utf8)
		let update = [kSecValueData as String: data]
		let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
		if status == errSecSuccess { return }
		guard status == errSecItemNotFound else { throw SelfUpdateAPIError(code: "local_save") }
		var item = query
		item[kSecValueData as String] = data
		item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
		guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
			throw SelfUpdateAPIError(code: "local_save")
		}
	}

	static func isValid(_ credential: String) -> Bool {
		(32...256).contains(credential.utf8.count) && credential.utf8.allSatisfy {
			(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
				|| $0 == 45 || $0 == 95 || $0 == 46
		}
	}
}

@MainActor
final class SelfUpdateKYQ {
	struct Response: Decodable {
		let ok: Bool
		let code: String?
		let status: String?
		let uploadToken: String?
		let manifestURL: URL?
		let version: String?
		let build: String?

		enum CodingKeys: String, CodingKey {
			case ok, code, status, version, build
			case uploadToken = "upload_token"
			case manifestURL = "manifest_url"
		}
	}

	private struct Preflight: Encodable {
		let udid: String
		let version: String
		let build: String
		let identity: SelfUpdateIdentity
	}

	private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
		func urlSession(
			_ session: URLSession, task: URLSessionTask,
			willPerformHTTPRedirection response: HTTPURLResponse,
			newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
		) {
			completionHandler(nil)
		}
	}

	private static let host = "kyq.kyzsapp.com"
	private static let path = "/self-update.php"
	private let session: URLSession

	init() {
		let config = URLSessionConfiguration.ephemeral
		config.httpShouldSetCookies = false
		config.httpCookieStorage = nil
		config.urlCache = nil
		config.requestCachePolicy = .reloadIgnoringLocalCacheData
		config.timeoutIntervalForResource = 150
		session = URLSession(configuration: config, delegate: RejectRedirect(), delegateQueue: nil)
	}

	deinit { session.finishTasksAndInvalidate() }

	func preflight(udid: String, version: String, build: String, identity: SelfUpdateIdentity, credential: String) async throws -> Response {
		var request = try request("preflight", method: "POST", credential: credential)
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		request.httpBody = try JSONEncoder().encode(Preflight(udid: udid, version: version, build: build, identity: identity))
		return try await fetch(request)
	}

	func sign(_ material: SelfUpdateSigningMaterial, uploadToken: String, id: String, credential: String) async throws -> Response {
		var request = try request("sign", method: "POST", credential: credential, timeout: 125)
		let boundary = "KYQ-" + UUID().uuidString
		request.setValue(id, forHTTPHeaderField: "Idempotency-Key")
		request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
		var body = Data()
		func add(_ field: String, value: Data, filename: String? = nil) {
			body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field)\"".utf8))
			if let filename {
				body.append(Data("; filename=\"\(filename)\"\r\nContent-Type: application/octet-stream".utf8))
			}
			body.append(Data("\r\n\r\n".utf8))
			body.append(value)
			body.append(Data("\r\n".utf8))
		}
		func data(_ url: URL, max: Int) throws -> Data {
			guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
			      (1...max).contains(size) else { throw SelfUpdateAPIError(code: "invalid_profile") }
			let bytes = try Data(contentsOf: url)
			guard (1...max).contains(bytes.count) else { throw SelfUpdateAPIError(code: "invalid_profile") }
			return bytes
		}
		guard !uploadToken.isEmpty, uploadToken.utf8.count <= 1024,
		      material.password.utf8.count <= 1024,
		      !material.password.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }) else {
			throw SelfUpdateAPIError(code: "invalid_certificate")
		}
		add("upload_token", value: Data(uploadToken.utf8))
		add("p12", value: try data(material.p12URL, max: 512 * 1024), filename: "identity.p12")
		add("profile", value: try data(material.profileURL, max: 2 * 1024 * 1024), filename: "profile.mobileprovision")
		if let url = material.extensionProfileURL {
			add("extension_profile", value: try data(url, max: 2 * 1024 * 1024), filename: "extension.mobileprovision")
		}
		add("password", value: Data(material.password.utf8))
		body.append(Data("--\(boundary)--\r\n".utf8))
		request.httpBody = body
		return try await fetch(request)
	}

	func status(id: String, credential: String) async throws -> Response {
		try await fetch(request("status", method: "GET", credential: credential, query: [.init(name: "request_id", value: id)]))
	}

	static func installURL(for manifest: URL) throws -> URL {
		guard let parts = URLComponents(url: manifest, resolvingAgainstBaseURL: false),
		      parts.scheme == "https", parts.host == host, parts.path == path,
		      parts.port == nil, parts.user == nil, parts.password == nil, parts.fragment == nil,
		      parts.queryItems?.filter({ $0.name == "action" }).map(\.value) == ["manifest"] else {
			throw SelfUpdateAPIError(code: "invalid_manifest")
		}
		guard let encoded = manifest.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
		      let result = URL(string: "itms-services://?action=download-manifest&url=\(encoded)") else {
			throw SelfUpdateAPIError(code: "invalid_manifest")
		}
		return result
	}

	private func request(_ action: String, method: String, credential: String, timeout: TimeInterval = 15, query: [URLQueryItem] = []) throws -> URLRequest {
		var parts = URLComponents()
		parts.scheme = "https"
		parts.host = Self.host
		parts.path = Self.path
		parts.queryItems = [.init(name: "action", value: action)] + query
		guard let url = parts.url, SelfUpdateCredential.isValid(credential) else {
			throw SelfUpdateAPIError(code: "credential_required")
		}
		var result = URLRequest(url: url, timeoutInterval: timeout)
		result.httpMethod = method
		result.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization")
		result.setValue("application/json", forHTTPHeaderField: "Accept")
		return result
	}

	private func fetch(_ request: URLRequest) async throws -> Response {
		let (data, reply) = try await session.data(for: request)
		guard let http = reply as? HTTPURLResponse, http.url == request.url, data.count <= 64 * 1024,
		      let response = try? JSONDecoder().decode(Response.self, from: data) else {
			throw URLError(.badServerResponse)
		}
		guard (200..<300).contains(http.statusCode), response.ok else {
			if let code = response.code { throw SelfUpdateAPIError(code: code) }
			if http.statusCode == 401 { throw SelfUpdateAPIError(code: "unauthorized") }
			throw URLError(.badServerResponse)
		}
		return response
	}
}
