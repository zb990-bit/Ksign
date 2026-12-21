//
//  P12CertificateInfo.swift
//  Ksign
//
//  Reads display fields from an imported P12, with the provision's
//  embedded developer certificate as fallback.
//  iOS does not expose SecCertificateCopyValues, so subject, issuer,
//  serial and validity are read from the certificate DER.
//

import Foundation
import Security
import CryptoKit

struct P12CertificateInfo {
	var commonName: String
	var organization: String
	var organizationalUnit: String
	var userID: String
	var country: String
	var serial: String
	var sha1: String
	var notBefore: Date?
	var notAfter: Date?
	var issuer: String

	var generationLabel: String? {
		let text = issuer.uppercased()
		if text.contains("G3") { return "G3" }
		if text.contains("G2") { return "G2" }
		if text.contains("G1") { return "G1" }
		return nil
	}

	static func load(for cert: CertificatePair, provision: Certificate?) -> P12CertificateInfo? {
		if let data = _p12Data(for: cert),
		   let parsed = _parseP12(data, password: cert.password ?? "") {
			return parsed
		}
		if let embedded = provision?.DeveloperCertificates?.first,
		   let parsed = _parseDER(embedded) {
			return parsed
		}
		return nil
	}

	private static func _p12Data(for cert: CertificatePair) -> Data? {
		if let data = cert.p12Data, !data.isEmpty {
			return data
		}
		guard let url = Storage.shared.getFile(.certificate, from: cert) else {
			return nil
		}
		return try? Data(contentsOf: url)
	}

	private static func _parseP12(_ data: Data, password: String) -> P12CertificateInfo? {
		let passwords = password.isEmpty ? [""] : [password, ""]
		for pass in passwords {
			let options = [kSecImportExportPassphrase as String: pass] as CFDictionary
			var items: CFArray?
			let status = SecPKCS12Import(data as CFData, options, &items)
			guard status == errSecSuccess,
				  let array = items as? [[String: Any]],
				  let first = array.first,
				  let identityObject = first[kSecImportItemIdentity as String]
			else {
				continue
			}
			let identity = identityObject as! SecIdentity
			var certificate: SecCertificate?
			let copyStatus = SecIdentityCopyCertificate(identity, &certificate)
			guard copyStatus == errSecSuccess, let certificate else { continue }
			return _info(from: certificate)
		}
		return nil
	}

	private static func _parseDER(_ data: Data) -> P12CertificateInfo? {
		guard let certificate = SecCertificateCreateWithData(kCFAllocatorDefault, data as CFData) else {
			return nil
		}
		return _info(from: certificate)
	}

	private static func _info(from certificate: SecCertificate) -> P12CertificateInfo {
		let der = SecCertificateCopyData(certificate) as Data
		let parsed = X509Fields.parse(der)
		let summary = (SecCertificateCopySubjectSummary(certificate) as String?) ?? ""
		let sha1 = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined()

		return P12CertificateInfo(
			commonName: parsed.subject.cn.isEmpty ? summary : parsed.subject.cn,
			organization: parsed.subject.organization,
			organizationalUnit: parsed.subject.organizationalUnit,
			userID: parsed.subject.userID,
			country: parsed.subject.country,
			serial: parsed.serial,
			sha1: sha1,
			notBefore: parsed.notBefore,
			notAfter: parsed.notAfter,
			issuer: parsed.issuer.displayName
		)
	}
}

private struct X509Fields {
	var subject = NameParts()
	var issuer = NameParts()
	var serial = ""
	var notBefore: Date?
	var notAfter: Date?

	struct NameParts {
		var cn = ""
		var organization = ""
		var organizationalUnit = ""
		var userID = ""
		var country = ""

		var displayName: String {
			if !cn.isEmpty { return cn }
			if !organization.isEmpty { return organization }
			return ""
		}
	}

	static func parse(_ der: Data) -> X509Fields {
		var fields = X509Fields()
		var reader = DERReader(der)
		guard let certificate = reader.readConstructed(0x30) else { return fields }
		var certReader = DERReader(certificate)
		guard let tbs = certReader.readConstructed(0x30) else { return fields }
		var tbsReader = DERReader(tbs)

		if tbsReader.peekTag() == 0xA0 {
			_ = tbsReader.readTLV()
		}
		if let serial = tbsReader.readTLV(), serial.tag == 0x02 {
			var bytes = Array(serial.value)
			if bytes.first == 0x00, bytes.count > 1 {
				bytes.removeFirst()
			}
			fields.serial = bytes.map { String(format: "%02X", $0) }.joined()
		}
		_ = tbsReader.readTLV() // signature algorithm
		if let issuer = tbsReader.readConstructed(0x30) {
			fields.issuer = parseName(issuer)
		}
		if let validity = tbsReader.readConstructed(0x30) {
			var validityReader = DERReader(validity)
			fields.notBefore = validityReader.readTime()
			fields.notAfter = validityReader.readTime()
		}
		if let subject = tbsReader.readConstructed(0x30) {
			fields.subject = parseName(subject)
		}
		return fields
	}

	private static func parseName(_ data: Data) -> NameParts {
		var parts = NameParts()
		var reader = DERReader(data)
		while let set = reader.readConstructed(0x31) {
			var setReader = DERReader(set)
			while let attribute = setReader.readConstructed(0x30) {
				var attributeReader = DERReader(attribute)
				guard let oid = attributeReader.readTLV(), oid.tag == 0x06,
					  let value = attributeReader.readTLV()
				else {
					continue
				}
				let text = decodeString(value)
				switch oid.value {
				case Data([0x55, 0x04, 0x03]):
					parts.cn = text
				case Data([0x55, 0x04, 0x0A]):
					parts.organization = text
				case Data([0x55, 0x04, 0x0B]):
					parts.organizationalUnit = text
				case Data([0x55, 0x04, 0x06]):
					parts.country = text
				case Data([0x09, 0x92, 0x26, 0x89, 0x93, 0xF2, 0x2C, 0x64, 0x01, 0x01]):
					parts.userID = text
				default:
					break
				}
			}
		}
		return parts
	}

	private static func decodeString(_ tlv: (tag: UInt8, value: Data)) -> String {
		switch tlv.tag {
		case 0x0C, 0x13, 0x16, 0x14:
			return String(data: tlv.value, encoding: .utf8)
				?? String(data: tlv.value, encoding: .isoLatin1)
				?? ""
		case 0x1E:
			return String(data: tlv.value, encoding: .utf16BigEndian) ?? ""
		default:
			return String(data: tlv.value, encoding: .utf8) ?? ""
		}
	}
}

private struct DERReader {
	private let data: Data
	private var offset = 0

	init(_ data: Data) {
		self.data = data
	}

	func peekTag() -> UInt8? {
		guard offset < data.count else { return nil }
		return data[offset]
	}

	mutating func readConstructed(_ tag: UInt8) -> Data? {
		guard let tlv = readTLV(), tlv.tag == tag else { return nil }
		return tlv.value
	}

	mutating func readTime() -> Date? {
		guard let tlv = readTLV() else { return nil }
		guard let text = String(data: tlv.value, encoding: .ascii) else { return nil }
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.timeZone = TimeZone(secondsFromGMT: 0)
		switch tlv.tag {
		case 0x17:
			formatter.dateFormat = text.count > 11 ? "yyMMddHHmmss'Z'" : "yyMMddHHmm'Z'"
		case 0x18:
			formatter.dateFormat = text.contains(".") ? "yyyyMMddHHmmss.SSS'Z'" : "yyyyMMddHHmmss'Z'"
		default:
			return nil
		}
		return formatter.date(from: text)
	}

	mutating func readTLV() -> (tag: UInt8, value: Data)? {
		guard offset < data.count else { return nil }
		let tag = data[offset]
		offset += 1
		guard let length = readLength(), offset + length <= data.count else { return nil }
		let value = data.subdata(in: offset..<(offset + length))
		offset += length
		return (tag, value)
	}

	private mutating func readLength() -> Int? {
		guard offset < data.count else { return nil }
		let first = data[offset]
		offset += 1
		if first & 0x80 == 0 {
			return Int(first)
		}
		let count = Int(first & 0x7F)
		guard count > 0, count <= 4, offset + count <= data.count else { return nil }
		var length = 0
		for _ in 0..<count {
			length = (length << 8) | Int(data[offset])
			offset += 1
		}
		return length
	}
}
