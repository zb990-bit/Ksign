//
//  URL+scheme.swift
//  Feather
//
//  Created by samara on 8.05.2025.
//

import Foundation.NSURL

extension URL {
	func validatedScheme(after marker: String) -> String? {
		guard let range = absoluteString.range(of: marker) else { return nil }
		let path = String(absoluteString[range.upperBound...])
		guard path.hasPrefix("https://") || path.hasPrefix("http://") else { return nil }
		return path
	}

	func queryValue(for name: String) -> String? {
		URLComponents(url: self, resolvingAgainstBaseURL: false)?
			.queryItems?
			.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?
			.value
	}
}
