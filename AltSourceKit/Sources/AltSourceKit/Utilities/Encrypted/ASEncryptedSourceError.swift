//
//  ASEncryptedSourceError.swift
//  AltSourceKit
//

import Foundation

public enum ASEncryptedSourceError: Error, LocalizedError {
	case invalidKey
	case invalidEnvelope
	case invalidBase64
	case rsaFailure(String)
	case remoteKeyFailure(String)
	case unsupportedFormat(String)
	case invalidJSON

	public var errorDescription: String? {
		switch self {
		case .invalidKey:
			return "Invalid decryption key."
		case .invalidEnvelope:
			return "Unrecognized encrypted source format."
		case .invalidBase64:
			return "Encrypted payload is not valid Base64."
		case .rsaFailure(let detail):
			return "RSA decrypt failed: \(detail)"
		case .remoteKeyFailure(let detail):
			return "Failed to fetch remote source keys: \(detail)"
		case .unsupportedFormat(let name):
			return "Encrypted format \(name) is not supported yet."
		case .invalidJSON:
			return "Decrypted source is not valid JSON."
		}
	}
}
