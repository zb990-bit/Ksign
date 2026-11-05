//
//  ASFlexibleURL.swift
//  AltSourceKit
//
//  Tolerant URL parsing for Chinese / AltStore sources (empty / relative / percent-encoding).
//

import Foundation

public enum ASFlexibleURL {
	/// Parse a URL string; returns nil for blank / invalid values.
	public static func parse(_ raw: String?) -> URL? {
		guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
			return nil
		}
		// Some sources omit scheme for absolute hosts: //cdn.example.com/a.png
		if s.hasPrefix("//") {
			s = "https:" + s
		}
		if let url = URL(string: s) {
			return url
		}
		if let encoded = s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed),
		   let url = URL(string: encoded) {
			return url
		}
		return nil
	}

	/// Make absolute against the repository JSON location when the URL has no scheme/host.
	public static func absolute(_ url: URL?, relativeTo base: URL) -> URL? {
		guard let url else { return nil }
		if let scheme = url.scheme?.lowercased(),
		   scheme == "http" || scheme == "https" || scheme == "ftp" {
			return url
		}
		let baseDir = base.deletingLastPathComponent()
		if let resolved = URL(string: url.relativeString, relativeTo: baseDir)?.absoluteURL {
			return resolved
		}
		return URL(string: url.absoluteString, relativeTo: baseDir)?.absoluteURL ?? url
	}

	public static func absoluteString(_ raw: String?, relativeTo base: URL) -> URL? {
		absolute(parse(raw), relativeTo: base)
	}
}
