//
//  UDIDLocalHTTPServer.swift
//  Ksign
//
//  Minimal 127.0.0.1 HTTP server for Profile Service UDID capture.
//

import Foundation
import Network

final class UDIDLocalHTTPServer {
	static let preferredPort: UInt16 = 5151
	static let callbackPath = "/udid"
	static let profilePath = "/udid.mobileconfig"

	private let port: UInt16
	private var listener: NWListener?
	private let queue = DispatchQueue(label: "cn.kyzsalist.udid.local-http")
	private let profileData: Data
	private let onUDID: (String) -> Void
	private var accepted = false

	init(port: UInt16 = preferredPort, profileData: Data, onUDID: @escaping (String) -> Void) {
		self.port = port
		self.profileData = profileData
		self.onUDID = onUDID
	}

	var profileURL: URL {
		URL(string: "http://127.0.0.1:\(port)\(Self.profilePath)")!
	}

	var callbackURLString: String {
		"http://127.0.0.1:\(port)\(Self.callbackPath)"
	}

	func start() throws {
		let params = NWParameters.tcp
		params.allowLocalEndpointReuse = true
		let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
		listener.newConnectionHandler = { [weak self] connection in
			self?.handle(connection)
		}
		listener.stateUpdateHandler = { state in
			if case .failed(let error) = state {
				print("UDIDLocalHTTPServer failed: \(error)")
			}
		}
		listener.start(queue: queue)
		self.listener = listener
	}

	func stop() {
		listener?.cancel()
		listener = nil
	}

	private func handle(_ connection: NWConnection) {
		connection.start(queue: queue)
		receiveHeader(on: connection, buffer: Data())
	}

	private func receiveHeader(on connection: NWConnection, buffer: Data) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
			guard let self else { return }
			if let error {
				print("UDIDLocalHTTPServer recv error: \(error)")
				connection.cancel()
				return
			}
			var buf = buffer
			if let data, !data.isEmpty {
				buf.append(data)
			}
			if let range = buf.range(of: Data("\r\n\r\n".utf8)) {
				let headerData = buf.subdata(in: buf.startIndex..<range.lowerBound)
				let header = String(data: headerData, encoding: .utf8) ?? ""
				let bodyStart = range.upperBound
				let initialBody = buf.subdata(in: bodyStart..<buf.endIndex)
				self.route(header: header, bodySoFar: initialBody, connection: connection)
				return
			}
			if isComplete {
				connection.cancel()
				return
			}
			self.receiveHeader(on: connection, buffer: buf)
		}
	}

	private func route(header: String, bodySoFar: Data, connection: NWConnection) {
		let lines = header.split(separator: "\r\n", omittingEmptySubsequences: false)
		guard let requestLine = lines.first else {
			connection.cancel()
			return
		}
		let parts = requestLine.split(separator: " ")
		guard parts.count >= 2 else {
			connection.cancel()
			return
		}
		let method = String(parts[0]).uppercased()
		let path = String(parts[1].split(separator: "?").first ?? parts[1])

		var contentLength = 0
		for line in lines.dropFirst() {
			let lower = line.lowercased()
			if lower.hasPrefix("content-length:") {
				let value = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
				contentLength = Int(value) ?? 0
			}
		}

		if method == "GET", path == Self.profilePath || path == "/" {
			respond(
				connection: connection,
				status: "200 OK",
				headers: [
					"Content-Type: application/x-apple-aspen-config",
					"Content-Disposition: attachment; filename=\"kyq-udid.mobileconfig\"",
					"Content-Length: \(profileData.count)",
					"Connection: close",
				],
				body: profileData
			)
			return
		}

		if method == "GET", path == "/done" {
			let html = """
			<!doctype html><html><head><meta charset="utf-8">
			<meta name="viewport" content="width=device-width,initial-scale=1">
			<title>UDID</title></head>
			<body style="font-family:-apple-system;padding:28px;text-align:center">
			<h2>已获取 UDID</h2>
			<p style="color:#666;line-height:1.5">请点左上角「完成」返回可玩签。<br>可在系统设置中删除临时描述文件。</p>
			</body></html>
			"""
			let data = Data(html.utf8)
			respond(
				connection: connection,
				status: "200 OK",
				headers: [
					"Content-Type: text/html; charset=utf-8",
					"Content-Length: \(data.count)",
					"Connection: close",
				],
				body: data
			)
			return
		}

		if method == "POST", path == Self.callbackPath || path.hasPrefix(Self.callbackPath + "/") {
			receiveBody(connection: connection, expected: contentLength, soFar: bodySoFar) { [weak self] body in
				guard let self else { return }
				let udid = Self.extractUDID(from: body)
				// Finish Profile Service with an empty Configuration profile.
				// 301→localhost often times out in Settings; returning a config ends the spinner.
				let finishProfile = Self.makeEmptyConfigurationProfile()
				self.respond(
					connection: connection,
					status: "200 OK",
					headers: [
						"Content-Type: application/x-apple-aspen-config",
						"Content-Length: \(finishProfile.count)",
						"Connection: close",
					],
					body: finishProfile
				) {
					guard let udid, !self.accepted else { return }
					self.accepted = true
					DispatchQueue.main.async {
						self.onUDID(udid)
					}
				}
			}
			return
		}

		let notFound = Data("Not Found".utf8)
		respond(
			connection: connection,
			status: "404 Not Found",
			headers: [
				"Content-Type: text/plain; charset=utf-8",
				"Content-Length: \(notFound.count)",
				"Connection: close",
			],
			body: notFound
		)
	}

	private func receiveBody(
		connection: NWConnection,
		expected: Int,
		soFar: Data,
		completion: @escaping (Data) -> Void
	) {
		if expected <= 0 {
			completion(soFar)
			return
		}
		if soFar.count >= expected {
			completion(Data(soFar.prefix(expected)))
			return
		}
		connection.receive(minimumIncompleteLength: 1, maximumLength: max(expected - soFar.count, 1)) { data, _, isComplete, error in
			if error != nil {
				completion(soFar)
				return
			}
			var next = soFar
			if let data {
				next.append(data)
			}
			if next.count >= expected || isComplete {
				completion(Data(next.prefix(max(expected, next.count))))
			} else {
				self.receiveBody(connection: connection, expected: expected, soFar: next, completion: completion)
			}
		}
	}

	private func respond(
		connection: NWConnection,
		status: String,
		headers: [String],
		body: Data,
		completion: (() -> Void)? = nil
	) {
		var message = "HTTP/1.1 \(status)\r\n"
		for header in headers {
			message += header + "\r\n"
		}
		message += "\r\n"
		var payload = Data(message.utf8)
		payload.append(body)
		connection.send(content: payload, completion: .contentProcessed { _ in
			completion?()
			// Delay close so Settings can fully read the empty Configuration response
			// (轻松签-style finish); closing too early can leave the install spinner hanging.
			DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
				connection.cancel()
			}
		})
	}

	static func extractUDID(from body: Data) -> String? {
		guard let xml = extractPlistXML(from: body) else { return nil }
		// Prefer keyed lookup; fall back to nearby text scan.
		if let regex = try? NSRegularExpression(pattern: #"<key>\s*UDID\s*</key>\s*<string>\s*([^<]+)\s*</string>"#, options: [.caseInsensitive]) {
			let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
			if let match = regex.firstMatch(in: xml, options: [], range: range),
			   match.numberOfRanges > 1,
			   let r = Range(match.range(at: 1), in: xml) {
				let value = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
				if isValidUDID(value) { return value }
			}
		}
		return nil
	}

	private static func extractPlistXML(from body: Data) -> String? {
		guard let begin = body.range(of: Data("<?xml".utf8)),
			  let endMarker = body.range(of: Data("</plist>".utf8), options: [.backwards]),
			  endMarker.lowerBound >= begin.lowerBound
		else {
			return String(data: body, encoding: .utf8)
		}
		let end = body.index(endMarker.upperBound, offsetBy: 0)
		return String(data: body[begin.lowerBound..<end], encoding: .utf8)
	}

	static func isValidUDID(_ value: String) -> Bool {
		let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
		return trimmed.count == 25 || trimmed.count == 40
	}

	/// Empty Configuration profile — ends Profile Service install UI without extra payloads.
	static func makeEmptyConfigurationProfile() -> Data {
		let uuid = UUID().uuidString
		let xml = """
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>PayloadContent</key>
			<array/>
			<key>PayloadDisplayName</key>
			<string>UDID</string>
			<key>PayloadIdentifier</key>
			<string>cn.kyzsalist.playablesign.udid.done</string>
			<key>PayloadRemovalDisallowed</key>
			<false/>
			<key>PayloadType</key>
			<string>Configuration</string>
			<key>PayloadUUID</key>
			<string>\(uuid)</string>
			<key>PayloadVersion</key>
			<integer>1</integer>
		</dict>
		</plist>
		"""
		return Data(xml.utf8)
	}

	/// Unsigned Profile Service plist pointing at local callback (fallback when remote signed profile unavailable).
	static func makeUnsignedProfileXML(callbackURL: String) -> Data {
		let uuid = UUID().uuidString
		let xml = """
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>PayloadContent</key>
			<dict>
				<key>URL</key>
				<string>\(xmlEscape(callbackURL))</string>
				<key>DeviceAttributes</key>
				<array>
					<string>UDID</string>
					<string>IMEI</string>
					<string>ICCID</string>
					<string>VERSION</string>
					<string>PRODUCT</string>
				</array>
			</dict>
			<key>PayloadOrganization</key>
			<string>i.kyzsalist.cn</string>
			<key>PayloadDisplayName</key>
			<string>查询设备UDID</string>
			<key>PayloadVersion</key>
			<integer>1</integer>
			<key>PayloadUUID</key>
			<string>\(uuid)</string>
			<key>PayloadIdentifier</key>
			<string>cn.kyzsalist.playablesign.udid</string>
			<key>PayloadDescription</key>
			<string>本文件仅用来获取设备UDID</string>
			<key>PayloadType</key>
			<string>Profile Service</string>
		</dict>
		</plist>
		"""
		return Data(xml.utf8)
	}

	private static func xmlEscape(_ value: String) -> String {
		value
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
			.replacingOccurrences(of: "\"", with: "&quot;")
			.replacingOccurrences(of: "'", with: "&apos;")
	}
}
