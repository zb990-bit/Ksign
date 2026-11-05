//
//  ASRSACryptor.swift
//  AltSourceKit
//
//  RSA PKCS#1 v1.5 decrypt via Security.framework.
//  On iOS, SecKeyCreateWithData expects RSA *private* keys as PKCS#1 DER
//  (BEGIN RSA PRIVATE KEY). PKCS#8 PEM must be unwrapped first.
//

import Foundation
import Security

enum ASRSACryptor {
	static func privateKey(fromPEM pem: String) throws -> SecKey {
		let der = try decodePEMBody(pem)
		var attempts: [String] = []

		// 1) Treat as PKCS#1 (typical for nuosike update.json akey).
		do {
			return try createPrivateKey(der: der)
		} catch {
			attempts.append("pkcs1: \(error.localizedDescription)")
		}

		// 2) Treat as PKCS#8 → unwrap inner PKCS#1 (AppStoreV1PrivateKey.pem).
		do {
			let pkcs1 = try unwrapPKCS8ToPKCS1(der)
			return try createPrivateKey(der: pkcs1)
		} catch {
			attempts.append("pkcs8-unwrap: \(error.localizedDescription)")
		}

		throw ASEncryptedSourceError.rsaFailure(attempts.joined(separator: " | "))
	}

	static func decryptPKCS1(data: Data, privateKey: SecKey) throws -> Data {
		var error: Unmanaged<CFError>?
		guard let plain = SecKeyCreateDecryptedData(
			privateKey,
			.rsaEncryptionPKCS1,
			data as CFData,
			&error
		) as Data? else {
			let detail = error?.takeRetainedValue().localizedDescription ?? "unknown"
			throw ASEncryptedSourceError.rsaFailure(detail)
		}
		return plain
	}

	/// Decrypt many equal-sized RSA blocks concurrently and concatenate in order.
	static func decryptPKCS1Blocks(_ data: Data, privateKey: SecKey, blockSize: Int = 256) throws -> Data {
		guard blockSize > 0, data.count % blockSize == 0 else {
			throw ASEncryptedSourceError.rsaFailure("Ciphertext length is not a multiple of \(blockSize)")
		}

		let blockCount = data.count / blockSize
		var parts = Array(repeating: Data(), count: blockCount)
		let lock = NSLock()
		var firstError: Error?

		DispatchQueue.concurrentPerform(iterations: blockCount) { index in
			lock.lock()
			let alreadyFailed = firstError != nil
			lock.unlock()
			if alreadyFailed { return }

			let start = index * blockSize
			let block = data.subdata(in: start..<(start + blockSize))
			do {
				let plain = try decryptPKCS1(data: block, privateKey: privateKey)
				lock.lock()
				parts[index] = plain
				lock.unlock()
			} catch {
				lock.lock()
				if firstError == nil { firstError = error }
				lock.unlock()
			}
		}

		if let firstError { throw firstError }

		var output = Data(capacity: data.count)
		for part in parts {
			output.append(part)
		}
		return output
	}

	// MARK: - PEM / ASN.1

	private static func decodePEMBody(_ pem: String) throws -> Data {
		let stripped = pem
			.replacingOccurrences(of: "-----BEGIN RSA PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----END RSA PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "\r", with: "")
			.replacingOccurrences(of: "\n", with: "")
			.replacingOccurrences(of: " ", with: "")
			.trimmingCharacters(in: .whitespacesAndNewlines)

		guard let der = Data(base64Encoded: stripped, options: .ignoreUnknownCharacters), !der.isEmpty else {
			throw ASEncryptedSourceError.rsaFailure("PEM Base64 decode failed")
		}
		return der
	}

	private static func createPrivateKey(der: Data) throws -> SecKey {
		// Do not force key size — mismatched bits yield OSStatus -50.
		let attrs: [String: Any] = [
			kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
			kSecAttrKeyClass as String: kSecAttrKeyClassPrivate
		]
		var error: Unmanaged<CFError>?
		guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else {
			let detail = error?.takeRetainedValue().localizedDescription ?? "SecKeyCreateWithData failed"
			throw ASEncryptedSourceError.rsaFailure(detail)
		}
		return key
	}

	/// Extract RSAPrivateKey OCTET STRING from PKCS#8 PrivateKeyInfo.
	private static func unwrapPKCS8ToPKCS1(_ pkcs8: Data) throws -> Data {
		guard pkcs8.first == 0x30 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 is not a SEQUENCE")
		}
		var idx = 1
		_ = try readASN1Length(pkcs8, index: &idx)

		guard idx < pkcs8.count, pkcs8[idx] == 0x02 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 missing version")
		}
		idx += 1
		let verLen = try readASN1Length(pkcs8, index: &idx)
		idx += verLen

		guard idx < pkcs8.count, pkcs8[idx] == 0x30 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 missing algorithm")
		}
		idx += 1
		let algLen = try readASN1Length(pkcs8, index: &idx)
		idx += algLen

		guard idx < pkcs8.count, pkcs8[idx] == 0x04 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 missing privateKey OCTET STRING")
		}
		idx += 1
		let keyLen = try readASN1Length(pkcs8, index: &idx)
		guard idx + keyLen <= pkcs8.count else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 privateKey truncated")
		}
		return pkcs8.subdata(in: idx..<(idx + keyLen))
	}

	private static func readASN1Length(_ data: Data, index: inout Int) throws -> Int {
		guard index < data.count else {
			throw ASEncryptedSourceError.rsaFailure("ASN.1 length overflow")
		}
		let first = Int(data[index])
		index += 1
		if first & 0x80 == 0 {
			return first
		}
		let count = first & 0x7f
		guard count > 0, count <= 3, index + count <= data.count else {
			throw ASEncryptedSourceError.rsaFailure("ASN.1 length invalid")
		}
		var value = 0
		for _ in 0..<count {
			value = (value << 8) | Int(data[index])
			index += 1
		}
		return value
	}
}
