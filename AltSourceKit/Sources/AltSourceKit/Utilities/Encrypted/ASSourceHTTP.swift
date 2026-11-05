//
//  ASSourceHTTP.swift
//  AltSourceKit
//
//  Shared session for encrypted / Chinese source hosts that fingerprint clients.
//

import Foundation

enum ASSourceHTTP {
	static let session: URLSession = {
		let config = URLSessionConfiguration.ephemeral
		config.timeoutIntervalForRequest = 60
		config.timeoutIntervalForResource = 120
		config.httpAdditionalHeaders = [
			"User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 NSKSign/27.1.1",
			"Accept": "application/json,text/plain,*/*"
		]
		return URLSession(configuration: config)
	}()
}
