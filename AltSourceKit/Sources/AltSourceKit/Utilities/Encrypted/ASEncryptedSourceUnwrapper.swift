//
//  ASEncryptedSourceUnwrapper.swift
//  AltSourceKit
//
//  Unwraps NSKSign-compatible encrypted source envelopes into plaintext JSON Data.
//  Order (per analysis doc): appstore_v1 → appstore_v2 → appstore → plain.
//

import Foundation

public enum ASEncryptedSourceUnwrapper {
	private static var v1PrivateKey: SecKey?
	private static let v1KeyLock = NSLock()

	/// If `data` is an encrypted envelope, decrypt to plaintext JSON bytes.
	/// Plain JSON sources are returned unchanged.
	public static func unwrap(_ data: Data) async throws -> Data {
		guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			return data
		}

		// Prefer the most specific encrypted field present.
		if let v1 = object["appstore_v1"] as? String, !v1.isEmpty {
			return try decryptV1(v1)
		}

		if let v2 = object["appstore_v2"] as? String, !v2.isEmpty {
			throw ASEncryptedSourceError.unsupportedFormat("appstore_v2")
		}

		if let legacy = object["appstore"] as? String, !legacy.isEmpty {
			return try await decryptLegacyAppstore(legacy)
		}

		return data
	}

	private static func decryptLegacyAppstore(_ encoded: String) async throws -> Data {
		guard let ciphertext = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else {
			throw ASEncryptedSourceError.invalidBase64
		}

		func decrypt(with key: Data) throws -> Data {
			let plain = try ASRC4.crypt(data: ciphertext, key: key)
			guard String(data: plain, encoding: .utf8) != nil,
				  (try? JSONSerialization.jsonObject(with: plain)) != nil
			else {
				throw ASEncryptedSourceError.invalidJSON
			}
			return plain
		}

		do {
			let key = try await ASNuosikeKeyStore.shared.rc4Key()
			return try decrypt(with: key)
		} catch {
			// Doc: refresh remote akey/bkey once if RSA/RC4/JSON validation fails.
			let key = try await ASNuosikeKeyStore.shared.rc4Key(forceRefresh: true)
			return try decrypt(with: key)
		}
	}

	private static func decryptV1(_ encoded: String) throws -> Data {
		guard let ciphertext = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters) else {
			throw ASEncryptedSourceError.invalidBase64
		}
		let key = try v1Key()
		let plain = try ASRSACryptor.decryptPKCS1Blocks(ciphertext, privateKey: key, blockSize: 256)
		guard String(data: plain, encoding: .utf8) != nil,
			  (try? JSONSerialization.jsonObject(with: plain)) != nil
		else {
			throw ASEncryptedSourceError.invalidJSON
		}
		return plain
	}

	private static func v1Key() throws -> SecKey {
		v1KeyLock.lock(); defer { v1KeyLock.unlock() }
		if let v1PrivateKey { return v1PrivateKey }

		guard let url = Bundle.module.url(forResource: "AppStoreV1PrivateKey", withExtension: "pem"),
			  let pem = try? String(contentsOf: url, encoding: .utf8)
		else {
			throw ASEncryptedSourceError.rsaFailure("Missing AppStoreV1PrivateKey.pem resource")
		}
		// v1 key is PKCS#8 PEM — must NOT reuse remote akey.
		let key = try ASRSACryptor.privateKey(fromPEM: pem)
		v1PrivateKey = key
		return key
	}
}
