//
//  ASRepositoryFetcher.swift
//  AltSourceKit
//
//  Fast path for loading repositories: download → unwrap encrypted envelopes → decode.
//

import Foundation

public enum ASRepositoryFetcher {
	/// Append device UDID query for Chinese sources that unlock downloadURL by UDID.
	public static func urlByAppendingDeviceUDID(_ url: URL, udid: String?) -> URL {
		guard let udid = udid?.trimmingCharacters(in: .whitespacesAndNewlines), !udid.isEmpty else {
			return url
		}
		guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
			return url
		}
		var items = components.queryItems ?? []
		let keys = Set(items.compactMap { $0.name.lowercased() })
		if !keys.contains("udid") {
			items.append(URLQueryItem(name: "udid", value: udid))
		}
		// Some sources also look at these aliases
		if !keys.contains("uuid") {
			items.append(URLQueryItem(name: "uuid", value: udid))
		}
		components.queryItems = items
		return components.url ?? url
	}

	public static func fetch(
		from url: URL,
		udid: String? = nil,
		session: URLSession? = nil
	) async throws -> ASRepository {
		let (repo, _) = try await fetchPayload(from: url, udid: udid, session: session)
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
	public static func fetchPayload(
		from url: URL,
		udid: String? = nil,
		session: URLSession? = nil
	) async throws -> (ASRepository, Data) {
		let session = session ?? ASSourceHTTP.session
		let requestURL = urlByAppendingDeviceUDID(url, udid: udid)
		let (data, response) = try await session.data(from: requestURL)
		if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
			throw URLError(.badServerResponse)
		}
		let plain = try await ASEncryptedSourceUnwrapper.unwrap(data)
		var repo = try decodeRepository(from: plain)
		repo.resolveRelativeURLs(against: url)
		return (repo, plain)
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
