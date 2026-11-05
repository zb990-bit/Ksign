//
//  ASNuosikeKeyStore.swift
//  AltSourceKit
//
//  Fetches / caches RC4 key material for legacy `appstore` sources:
//  update.json → RSA private key (akey), key.json → RSA-wrapped RC4 key (bkey).
//

import Foundation

public final class ASNuosikeKeyStore: @unchecked Sendable {
	public static let shared = ASNuosikeKeyStore()

	private let updateURL = URL(string: "https://api.nuosike.com/update.json")!
	private let keyURL = URL(string: "https://api.nuosike.com/key.json")!

	private let lock = NSLock()
	private var cachedRC4Key: Data?
	private var inFlight: Task<Data, Error>?

	private init() {}

	/// Returns RC4 key bytes (`bkey`). Refreshes remote config when needed.
	public func rc4Key(forceRefresh: Bool = false) async throws -> Data {
		if !forceRefresh {
			lock.lock()
			let cached = cachedRC4Key
			lock.unlock()
			if let cached { return cached }
		}

		let task: Task<Data, Error> = {
			lock.lock()
			defer { lock.unlock() }
			if !forceRefresh, let existing = inFlight {
				return existing
			}
			let created = Task { try await self.fetchRC4Key() }
			inFlight = created
			return created
		}()

		do {
			let key = try await task.value
			lock.lock()
			if inFlight == nil || cachedRC4Key != nil {
				// keep
			}
			inFlight = nil
			lock.unlock()
			return key
		} catch {
			lock.lock()
			inFlight = nil
			lock.unlock()
			throw error
		}
	}

	private func fetchRC4Key() async throws -> Data {
		do {
			return try await fetchRC4KeyOnce()
		} catch {
			lock.lock()
			cachedRC4Key = nil
			lock.unlock()
			return try await fetchRC4KeyOnce()
		}
	}

	private func fetchRC4KeyOnce() async throws -> Data {
		struct RulePayload: Decodable { let rule: String }

		async let updateData = data(from: updateURL)
		async let keyData = data(from: keyURL)
		let (updateBytes, keyBytes) = try await (updateData, keyData)

		let update = try JSONDecoder().decode(RulePayload.self, from: updateBytes)
		let keyPayload = try JSONDecoder().decode(RulePayload.self, from: keyBytes)

		guard let pemData = Data(base64Encoded: update.rule, options: .ignoreUnknownCharacters),
			  let pem = String(data: pemData, encoding: .utf8),
			  pem.contains("PRIVATE KEY")
		else {
			throw ASEncryptedSourceError.remoteKeyFailure("update.json.rule is not valid Base64 PEM")
		}
		guard let encryptedKey = Data(base64Encoded: keyPayload.rule, options: .ignoreUnknownCharacters),
			  !encryptedKey.isEmpty
		else {
			throw ASEncryptedSourceError.remoteKeyFailure("key.json.rule is not valid Base64")
		}

		let privateKey = try ASRSACryptor.privateKey(fromPEM: pem)
		let rc4Key = try ASRSACryptor.decryptPKCS1(data: encryptedKey, privateKey: privateKey)
		guard !rc4Key.isEmpty else {
			throw ASEncryptedSourceError.remoteKeyFailure("Decrypted RC4 key is empty")
		}

		lock.lock()
		cachedRC4Key = rc4Key
		lock.unlock()
		return rc4Key
	}

	private func data(from url: URL) async throws -> Data {
		do {
			let (data, response) = try await ASSourceHTTP.session.data(from: url)
			if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
				throw ASEncryptedSourceError.remoteKeyFailure("HTTP \(http.statusCode) for \(url.host ?? "")")
			}
			return data
		} catch let error as ASEncryptedSourceError {
			throw error
		} catch {
			throw ASEncryptedSourceError.remoteKeyFailure(error.localizedDescription)
		}
	}
}
