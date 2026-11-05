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

	public struct UnlockResult: Sendable {
		public var ok: Bool
		public var message: String
	}

	/// 提交卡密：`/appstore?udid=&code=` → `{"code":0,"msg":"..."}`（不是应用列表）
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
			let lower = msg.lowercased()
			// 成功 / 已绑定本机（再次提交会提示已使用）都视为可继续拉列表
			let ok =
				lower.contains("ok")
				|| msg.contains("成功")
				|| msg.contains("已使用")
				|| msg.contains("已激活")
			return UnlockResult(ok: ok, message: msg.isEmpty ? (ok ? "OK" : "Failed") : msg)
		}

		// 少数源可能直接回应用列表
		if (try? decodeRepository(from: data)) != nil {
			return UnlockResult(ok: true, message: "OK")
		}
		if let plain = try? await ASEncryptedSourceUnwrapper.unwrap(data),
		   (try? decodeRepository(from: plain)) != nil {
			return UnlockResult(ok: true, message: "OK")
		}

		return UnlockResult(ok: false, message: String(data: data, encoding: .utf8) ?? "Unlock failed")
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
