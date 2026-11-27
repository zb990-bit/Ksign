//
//  APICrypto.swift
//  Ksign
//
//  与 i.kyzsalist.cn 接口的 AES-256-GCM 加密封装。
//  报文格式: { "v":1, "n":"<b64 nonce>", "c":"<b64 ciphertext+tag>" }
//

import Foundation
import CryptoKit

enum APICrypto {
	/// 与服务端 `includes/api_crypto.php` 保持一致（32 字节）。
	private static let keyBytes: [UInt8] = [
		0x6B, 0x79, 0x71, 0x2E, 0x70, 0x73, 0x2E, 0x61, // kyq.ps.a
		0x70, 0x69, 0x2E, 0x76, 0x31, 0x2E, 0x67, 0x63, // pi.v1.gc
		0x6D, 0x2E, 0x32, 0x30, 0x32, 0x36, 0x31, 0x31, // m.202611
		0x2E, 0x73, 0x33, 0x63, 0x72, 0x65, 0x74, 0x21, // .s3cret!
	]
	
	private static var key: SymmetricKey {
		SymmetricKey(data: Data(keyBytes))
	}
	
	static func sealJSONObject(_ object: [String: Any]) throws -> Data {
		let plain = try JSONSerialization.data(withJSONObject: object, options: [])
		return try seal(plain)
	}
	
	static func seal(_ plain: Data) throws -> Data {
		let sealed = try AES.GCM.seal(plain, using: key)
		guard let combined = sealed.combined else {
			throw URLError(.cannotEncodeContentData)
		}
		// combined = nonce(12) + ciphertext + tag(16)
		let nonce = combined.prefix(12)
		let body = combined.dropFirst(12)
		let envelope: [String: Any] = [
			"v": 1,
			"n": Data(nonce).base64EncodedString(),
			"c": Data(body).base64EncodedString(),
		]
		return try JSONSerialization.data(withJSONObject: envelope, options: [])
	}
	
	static func openJSONObject(_ data: Data) throws -> [String: Any] {
		let plain = try open(data)
		guard let obj = try JSONSerialization.jsonObject(with: plain) as? [String: Any] else {
			throw URLError(.cannotParseResponse)
		}
		return obj
	}
	
	static func open(_ data: Data) throws -> Data {
		guard
			let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
			let nB64 = obj["n"] as? String,
			let cB64 = obj["c"] as? String,
			let nonceData = Data(base64Encoded: nB64),
			let body = Data(base64Encoded: cB64),
			nonceData.count == 12
		else {
			throw URLError(.cannotParseResponse)
		}
		var combined = Data()
		combined.append(nonceData)
		combined.append(body)
		let box = try AES.GCM.SealedBox(combined: combined)
		return try AES.GCM.open(box, using: key)
	}
	
	/// 若响应是加密信封则解密，否则按明文 JSON 解析（兼容旧接口）。
	static func openJSONObjectCompatible(_ data: Data) throws -> [String: Any] {
		if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
		   obj["n"] is String, obj["c"] is String {
			return try openJSONObject(data)
		}
		guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			throw URLError(.cannotParseResponse)
		}
		return obj
	}
}
