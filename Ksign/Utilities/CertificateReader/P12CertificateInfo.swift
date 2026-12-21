//
//  P12CertificateInfo.swift
//  Ksign
//
//  Reads display fields from an imported P12, with the provision's
//  embedded developer certificate as fallback.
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
		let values = SecCertificateCopyValues(certificate, nil, nil) as? [String: Any] ?? [:]
		let subject = _nameValues(values[kSecOIDX509V1SubjectName as String])
		let issuer = _nameValues(values[kSecOIDX509V1IssuerName as String])
		let summary = (SecCertificateCopySubjectSummary(certificate) as String?) ?? ""
		let der = SecCertificateCopyData(certificate) as Data
		let sha1 = Insecure.SHA1.hash(data: der).map { String(format: "%02X", $0) }.joined()

		return P12CertificateInfo(
			commonName: subject.cn.isEmpty ? summary : subject.cn,
			organization: subject.organization,
			organizationalUnit: subject.organizationalUnit,
			userID: subject.userID,
			country: subject.country,
			serial: _serial(values[kSecOIDX509V1SerialNumber as String]),
			sha1: sha1,
			notBefore: _date(values[kSecOIDX509V1ValidityNotBefore as String]),
			notAfter: _date(values[kSecOIDX509V1ValidityNotAfter as String]),
			issuer: issuer.displayName
		)
	}

	private struct _NameParts {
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

	private static func _nameValues(_ raw: Any?) -> _NameParts {
		var parts = _NameParts()
		guard
			let dict = raw as? [String: Any],
			let entries = dict[kSecPropertyKeyValue as String] as? [[String: Any]]
		else {
			return parts
		}

		for entry in entries {
			let label = entry[kSecPropertyKeyLabel as String] as? String ?? ""
			let value = entry[kSecPropertyKeyValue as String] as? String ?? ""
			switch label {
			case "CN", "Common Name", kSecOIDCommonName as String:
				parts.cn = value
			case "O", "Organization", kSecOIDOrganizationName as String:
				parts.organization = value
			case "OU", "Organizational Unit", kSecOIDOrganizationalUnitName as String:
				parts.organizationalUnit = value
			case "UID", "User ID", "0.9.2342.19200300.100.1.1":
				parts.userID = value
			case "C", "Country", kSecOIDCountryName as String:
				parts.country = value
			default:
				break
			}
		}
		return parts
	}

	private static func _serial(_ raw: Any?) -> String {
		guard let dict = raw as? [String: Any] else { return "" }
		if let text = dict[kSecPropertyKeyValue as String] as? String {
			return text.replacingOccurrences(of: " ", with: "").uppercased()
		}
		if let data = dict[kSecPropertyKeyValue as String] as? Data {
			return data.map { String(format: "%02X", $0) }.joined()
		}
		return ""
	}

	private static func _date(_ raw: Any?) -> Date? {
		guard let dict = raw as? [String: Any] else { return nil }
		if let date = dict[kSecPropertyKeyValue as String] as? Date {
			return date
		}
		if let interval = dict[kSecPropertyKeyValue as String] as? TimeInterval {
			// Security framework validity dates are CFAbsoluteTime.
			return Date(timeIntervalSinceReferenceDate: interval)
		}
		if let number = dict[kSecPropertyKeyValue as String] as? NSNumber {
			return Date(timeIntervalSinceReferenceDate: number.doubleValue)
		}
		return nil
	}
}
