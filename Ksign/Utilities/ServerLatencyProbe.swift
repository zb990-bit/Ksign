//
//  ServerLatencyProbe.swift
//  Feather
//
//  HTTPS RTT for install manifest hosts (Fully Local skipped).
//

import Foundation

enum ServerLatencyProbe {
	/// Overseas manifest host (palera)
	static let overseasHost = "api.palera.in"
	/// Domestic manifest host
	static let domesticHost = "i.kyzsalist.cn"
	
	/// Measure round-trip ms via short HTTPS request. `nil` = failed / timeout.
	static func measure(host: String, timeout: TimeInterval = 4) async -> Int? {
		var comps = URLComponents()
		comps.scheme = "https"
		comps.host = host
		comps.path = "/"
		guard let url = comps.url else { return nil }
		
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
		request.httpMethod = "HEAD"
		
		let start = CFAbsoluteTimeGetCurrent()
		do {
			let (_, response) = try await URLSession.shared.data(for: request)
			_ = response
			let ms = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
			return max(ms, 1)
		} catch {
			// Some hosts reject HEAD — fall back to GET
			var get = request
			get.httpMethod = "GET"
			let start2 = CFAbsoluteTimeGetCurrent()
			do {
				let (_, _) = try await URLSession.shared.data(for: get)
				let ms = Int(((CFAbsoluteTimeGetCurrent() - start2) * 1000).rounded())
				return max(ms, 1)
			} catch {
				return nil
			}
		}
	}
	
	static func color(forMs ms: Int) -> ColorToken {
		if ms <= 120 { return .good }
		if ms <= 250 { return .ok }
		return .bad
	}
	
	enum ColorToken {
		case good, ok, bad
	}
}
