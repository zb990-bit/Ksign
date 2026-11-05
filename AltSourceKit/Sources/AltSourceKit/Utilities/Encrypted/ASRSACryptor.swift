//
//  ASRSACryptor.swift
//  AltSourceKit
//
//  RSA PKCS#1 v1.5 decrypt via Security.framework.
//  iOS SecKeyCreateWithData expects RSA private keys in PKCS#1 form.
//

import Foundation
import Security

enum ASRSACryptor {
	static func privateKey(fromPEM pem: String) throws -> SecKey {
		let stripped = pem
			.replacingOccurrences(of: "-----BEGIN RSA PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----END RSA PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
			.replacingOccurrences(of: "\r", with: "")
			.replacingOccurrences(of: "\n", with: "")
			.replacingOccurrences(of: " ", with: "")

		guard let der = Data(base64Encoded: stripped, options: .ignoreUnknownCharacters) else {
			throw ASEncryptedSourceError.rsaFailure("PEM Base64 decode failed")
		}

		// `BEGIN RSA PRIVATE KEY` → PKCS#1 DER (what SecKey wants on iOS).
		if pem.contains("BEGIN RSA PRIVATE KEY") {
			return try createPrivateKey(der: der)
		}

		// `BEGIN PRIVATE KEY` → PKCS#8; try as-is, then unwrap to PKCS#1.
		if pem.contains("BEGIN PRIVATE KEY") {
			if let key = try? createPrivateKey(der: der) {
				return key
			}
			return try createPrivateKey(der: try unwrapPKCS8ToPKCS1(der))
		}

		if let key = try? createPrivateKey(der: der) {
			return key
		}
		return try createPrivateKey(der: try unwrapPKCS8ToPKCS1(der))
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

		// version INTEGER
		guard pkcs8[idx] == 0x02 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 missing version")
		}
		idx += 1
		let verLen = try readASN1Length(pkcs8, index: &idx)
		idx += verLen

		// AlgorithmIdentifier SEQUENCE
		guard pkcs8[idx] == 0x30 else {
			throw ASEncryptedSourceError.rsaFailure("PKCS#8 missing algorithm")
		}
		idx += 1
		let algLen = try readASN1Length(pkcs8, index: &idx)
		idx += algLen

		// privateKey OCTET STRING
		guard pkcs8[idx] == 0x04 else {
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
