//
//  ASRSACryptor.swift
//  AltSourceKit
//
//  RSA PKCS#1 v1.5 decrypt via Security.framework (PKCS#1 / PKCS#8 PEM).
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

		guard let der = Data(base64Encoded: stripped) else {
			throw ASEncryptedSourceError.rsaFailure("PEM Base64 decode failed")
		}

		// PKCS#8 (BEGIN PRIVATE KEY) can be imported directly.
		if pem.contains("BEGIN PRIVATE KEY") {
			return try createPrivateKey(der: der)
		}

		// PKCS#1 (BEGIN RSA PRIVATE KEY) → wrap as PKCS#8 PrivateKeyInfo.
		let pkcs8 = wrapPKCS1ToPKCS8(der)
		return try createPrivateKey(der: pkcs8)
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
		let attrs: [String: Any] = [
			kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
			kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
			kSecAttrKeySizeInBits as String: 2048
		]
		var error: Unmanaged<CFError>?
		guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else {
			let detail = error?.takeRetainedValue().localizedDescription ?? "SecKeyCreateWithData failed"
			throw ASEncryptedSourceError.rsaFailure(detail)
		}
		return key
	}

	/// Minimal PKCS#8 wrap for PKCS#1 RSAPrivateKey DER.
	private static func wrapPKCS1ToPKCS8(_ pkcs1: Data) -> Data {
		// PrivateKeyInfo ::= SEQUENCE {
		//   version Version,
		//   privateKeyAlgorithm AlgorithmIdentifier,
		//   privateKey OCTET STRING
		// }
		let rsaOID: [UInt8] = [
			0x30, 0x0d,
			0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01,
			0x05, 0x00
		]
		var inner = Data([0x02, 0x01, 0x00]) // version
		inner.append(contentsOf: rsaOID)
		inner.append(asn1OctetString(pkcs1))
		return asn1Sequence(inner)
	}

	private static func asn1Length(_ length: Int) -> Data {
		if length < 0x80 {
			return Data([UInt8(length)])
		} else if length <= 0xff {
			return Data([0x81, UInt8(length)])
		} else {
			return Data([0x82, UInt8((length >> 8) & 0xff), UInt8(length & 0xff)])
		}
	}

	private static func asn1OctetString(_ data: Data) -> Data {
		var out = Data([0x04])
		out.append(asn1Length(data.count))
		out.append(data)
		return out
	}

	private static func asn1Sequence(_ data: Data) -> Data {
		var out = Data([0x30])
		out.append(asn1Length(data.count))
		out.append(data)
		return out
	}
}
