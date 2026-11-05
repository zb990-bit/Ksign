//
//  ASRepositoryFetcher.swift
//  AltSourceKit
//
//  Fast path for loading repositories: download → unwrap encrypted envelopes → decode.
//

import Foundation

public enum ASRepositoryFetcher {
	public static func fetch(from url: URL, session: URLSession? = nil) async throws -> ASRepository {
		let session = session ?? ASSourceHTTP.session
		let (data, response) = try await session.data(from: url)
		if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
			throw URLError(.badServerResponse)
		}
		let plain = try await ASEncryptedSourceUnwrapper.unwrap(data)
		return try decodeRepository(from: plain)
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
