//
//  ASRepositoryFetcher.swift
//  AltSourceKit
//
//  Fast path for loading repositories: download → unwrap encrypted envelopes → decode.
//

import Foundation

public enum ASRepositoryFetcher {
	/// Append device UDID / unlock code query for Chinese sources.
	public static func urlByAppendingUnlockParams(
		_ url: URL,
		udid: String? = nil,
		unlockCode: String? = nil
	) -> URL {
		guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
			return url
		}
		var items = components.queryItems ?? []
		let keys = Set(items.compactMap { $0.name.lowercased() })

		if let udid = udid?.trimmingCharacters(in: .whitespacesAndNewlines), !udid.isEmpty {
			if !keys.contains("udid") {
				items.append(URLQueryItem(name: "udid", value: udid))
			}
			if !keys.contains("uuid") {
				items.append(URLQueryItem(name: "uuid", value: udid))
			}
		}

		if let code = unlockCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty {
			for name in ["code", "kami", "card", "unlock"] where !keys.contains(name) {
				items.append(URLQueryItem(name: name, value: code))
			}
		}

		components.queryItems = items.isEmpty ? nil : items
		return components.url ?? url
	}

	/// Append device UDID query for Chinese sources that unlock downloadURL by UDID.
	public static func urlByAppendingDeviceUDID(_ url: URL, udid: String?) -> URL {
		urlByAppendingUnlockParams(url, udid: udid, unlockCode: nil)
	}

	public static func fetch(
		from url: URL,
		udid: String? = nil,
		unlockCode: String? = nil,
		session: URLSession? = nil
	) async throws -> ASRepository {
		let (repo, _) = try await fetchPayload(
			from: url,
			udid: udid,
			unlockCode: unlockCode,
			session: session
		)
		return repo
	}

	/// Decode + resolve relative URLs (for disk cache restore).
	public static func decodeRepository(from data: Data, relativeTo repositoryURL: URL?) throws -> ASRepository {
		var repo = try decodeRepository(from: data)
		if let repositoryURL {
			repo.resolveRelativeURLs(against: repositoryURL)
		}
		return repo
	}

	/// Fetch and also return the unwrapped JSON payload for caching.
	/// 注意：中文源带 `code=` 时服务端返回的是解锁结果 JSON，不是应用列表；列表请求不要传 unlockCode。
	public static func fetchPayload(
		from url: URL,
		udid: String? = nil,
		unlockCode: String? = nil,
		session: URLSession? = nil
	) async throws -> (ASRepository, Data) {
		let session = session ?? ASSourceHTTP.session
		let requestURL = urlByAppendingUnlockParams(url, udid: udid, unlockCode: unlockCode)
		let (data, response) = try await session.data(from: requestURL)
		if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
			throw URLError(.badServerResponse)
		}
		let plain = try await ASEncryptedSourceUnwrapper.unwrap(data)
		var repo = try decodeRepository(from: plain)
		repo.resolveRelativeURLs(against: url)
		return (repo, plain)
	}

	/// 后台 `fa_kami` 卡密接口结果（ios.kyzspage App.php）
	public enum UnlockOutcome: Sendable, Equatable {
		/// `ok，解锁成功`：卡密未使用，已绑定当前 UDID
		case activated(message: String)
		/// `解锁码已使用`：可能绑在本机或他机，需再用 UDID 拉列表确认
		case alreadyUsed(message: String)
		/// `解锁码不存在` 等：拒绝
		case rejected(message: String)
	}

	public struct UnlockResult: Sendable {
		public var outcome: UnlockOutcome
		public var message: String {
			switch outcome {
			case .activated(let m), .alreadyUsed(let m), .rejected(let m): return m
			}
		}
	}

	/// 提交卡密：`/appstore?udid=&code=` → `{"code":0,"msg":"..."}`（不是应用列表）
	/// 严格按后台文案判定，乱输卡密只会得到「不存在/已使用」，不会当成成功。
	public static func submitUnlockCode(
		to url: URL,
		udid: String?,
		code: String,
		session: URLSession? = nil
	) async throws -> UnlockResult {
		let session = session ?? ASSourceHTTP.session
		let requestURL = urlByAppendingUnlockParams(url, udid: udid, unlockCode: code)
		let (data, response) = try await session.data(from: requestURL)
		if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
			throw URLError(.badServerResponse)
		}

		struct Envelope: Decodable {
			var code: Int?
			var msg: String?
			var message: String?
		}

		if let env = try? JSONDecoder().decode(Envelope.self, from: data) {
			let msg = (env.msg ?? env.message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
			let outcome = classifyUnlockMessage(msg)
			return UnlockResult(outcome: outcome)
		}

		// 明文/加密应用列表：少数源提交码后直接放行列表
		if (try? decodeRepository(from: data)) != nil {
			return UnlockResult(outcome: .activated(message: "OK"))
		}
		if let plain = try? await ASEncryptedSourceUnwrapper.unwrap(data),
		   (try? decodeRepository(from: plain)) != nil {
			return UnlockResult(outcome: .activated(message: "OK"))
		}

		let raw = String(data: data, encoding: .utf8)?
			.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		return UnlockResult(outcome: .rejected(message: raw.isEmpty ? "Unlock failed" : raw))
	}

	private static func classifyUnlockMessage(_ msg: String) -> UnlockOutcome {
		let text = msg.trimmingCharacters(in: .whitespacesAndNewlines)
		if text.isEmpty {
			return .rejected(message: "Unlock failed")
		}
		// 后台 App.php：解锁码不存在 / 解锁码已使用 / ok，解锁成功
		if text.contains("不存在") || text.contains("无效") || text.contains("错误") {
			return .rejected(message: text)
		}
		if text.contains("已使用") {
			return .alreadyUsed(message: text)
		}
		if text.contains("成功") || text.lowercased().hasPrefix("ok") {
			return .activated(message: text)
		}
		if text.contains("到期") || text.contains("过期") {
			return .rejected(message: text)
		}
		// 未知文案一律拒绝，避免胡乱输入被当成成功
		return .rejected(message: text)
	}

	public static func fetch(from urlString: String, session: URLSession? = nil) async throws -> ASRepository {
		guard let url = URL(string: urlString) else {
			throw URLError(.badURL)
		}
		return try await fetch(from: url, session: session)
	}

	public static func decodeRepository(from data: Data) throws -> ASRepository {
		let decoder = JSONDecoder()
		return try decoder.decode(ASRepository.self, from: data)
	}
}
