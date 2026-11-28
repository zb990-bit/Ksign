//
//  LocalInstallCertificateManager.swift
//  Ksign
//
//  「完全本地」专用：本机 .localhost 证书 + 可信任根证书描述文件。
//  不影响国内/国外服务器模式（仍用外网清单 + 本机 HTTP）。
//

import Foundation
import UIKit

enum LocalInstallCertificateManager {
	static let hostName = "playablesign.localhost"
	
	private static var directory: URL {
		URL.documentsDirectory
			.appendingPathComponent("App", isDirectory: true)
			.appendingPathComponent("Server", isDirectory: true)
			.appendingPathComponent("Local", isDirectory: true)
	}
	
	static var serverCrtURL: URL { directory.appendingPathComponent("server.crt") }
	static var serverPemURL: URL { directory.appendingPathComponent("server.pem") }
	static var commonNameURL: URL { directory.appendingPathComponent("commonName.txt") }
	static var caCrtURL: URL { directory.appendingPathComponent("ca.crt") }
	static var caDerURL: URL { directory.appendingPathComponent("ca.der") }
	static var caDisplayNameURL: URL { directory.appendingPathComponent("caCommonName.txt") }
	
	/// 确保本地证书已落到 Documents；成功返回 commonName（如 playablesign.localhost）
	@discardableResult
	static func ensureInstalled() -> String? {
		let fm = FileManager.default
		try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
		
		let needed: [(String, String, URL)] = [
			("local_server", "crt", serverCrtURL),
			("local_server", "pem", serverPemURL),
			("local_commonName", "txt", commonNameURL),
			("local_ca", "crt", caCrtURL),
			("local_ca", "der", caDerURL),
			("local_caCommonName", "txt", caDisplayNameURL),
		]
		
		for (name, ext, dest) in needed {
			if fm.fileExists(atPath: dest.path) { continue }
			guard let src = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "LocalInstall")
					?? Bundle.main.url(forResource: name, withExtension: ext) else {
				print("[LocalInstall] missing bundle resource \(name).\(ext)")
				return nil
			}
			do {
				try fm.copyItem(at: src, to: dest)
			} catch {
				print("[LocalInstall] copy \(name).\(ext) failed: \(error)")
				return nil
			}
		}
		
		guard
			fm.fileExists(atPath: serverCrtURL.path),
			fm.fileExists(atPath: serverPemURL.path),
			fm.fileExists(atPath: caDerURL.path)
		else {
			return nil
		}
		
		if let cn = try? String(contentsOf: commonNameURL, encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines),
		   !cn.isEmpty {
			return cn
		}
		return hostName
	}
	
	static var displayCAName: String {
		if let s = try? String(contentsOf: caDisplayNameURL, encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines),
		   !s.isEmpty {
			return s
		}
		return "IPA 本地安装"
	}
	
	/// 生成安装根证书的 .mobileconfig（PayloadDisplayName 用中文）
	static func makeMobileconfigData() -> Data? {
		_ = ensureInstalled()
		guard let der = try? Data(contentsOf: caDerURL) else { return nil }
		
		let uuidProfile = UUID().uuidString
		let uuidPayload = UUID().uuidString
		let b64 = der.base64EncodedString()
		let display = displayCAName
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
		
		// 描述文件安装后，需在「证书信任设置」开启完全信任
		let xml = """
		<?xml version="1.0" encoding="UTF-8"?>
		<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
		<plist version="1.0">
		<dict>
			<key>PayloadContent</key>
			<array>
				<dict>
					<key>PayloadCertificateFileName</key>
					<string>PlayableSignLocalCA.cer</string>
					<key>PayloadContent</key>
					<data>\(b64)</data>
					<key>PayloadDescription</key>
					<string>可玩签完全本地安装根证书</string>
					<key>PayloadDisplayName</key>
					<string>\(display)</string>
					<key>PayloadIdentifier</key>
					<string>cn.kyzsalist.PlayableSign.localinstall.ca</string>
					<key>PayloadType</key>
					<string>com.apple.security.root</string>
					<key>PayloadUUID</key>
					<string>\(uuidPayload)</string>
					<key>PayloadVersion</key>
					<integer>1</integer>
				</dict>
			</array>
			<key>PayloadDescription</key>
			<string>安装后请到：设置 → 通用 → 关于本机 → 证书信任设置，开启「\(display)」完全信任。</string>
			<key>PayloadDisplayName</key>
			<string>\(display)</string>
			<key>PayloadIdentifier</key>
			<string>cn.kyzsalist.PlayableSign.localinstall.profile</string>
			<key>PayloadRemovalDisallowed</key>
			<false/>
			<key>PayloadType</key>
			<string>Configuration</string>
			<key>PayloadUUID</key>
			<string>\(uuidProfile)</string>
			<key>PayloadVersion</key>
			<integer>1</integer>
		</dict>
		</plist>
		"""
		return xml.data(using: .utf8)
	}
	
	/// HTTPS 直链已签名 CA 描述（与 UDID / kyq 同款：应用内 Safari 直接打开 .mobileconfig）。
	private static let remoteTrustProfileBase = "https://i.kyzsalist.cn/api/local-install-ca.php"
	
	/// 每次生成带时间戳的直链。**不要**先用 URLSession 预下载同一 URL，否则 SFSafari 第一次常不弹「允许」。
	static func makeRemoteTrustProfileURL() -> URL {
		var c = URLComponents(string: remoteTrustProfileBase)!
		c.queryItems = [
			URLQueryItem(name: "t", value: String(Int(Date().timeIntervalSince1970 * 1000))),
		]
		return c.url!
	}
	
	/// 轻量探测远端是否可用（不下载描述本体）；失败再本机 HTTP 兜底。
	static func prepareTrustProfileURL(completion: @escaping (URL?) -> Void) {
		let openURL = makeRemoteTrustProfileURL()
		var probe = URLComponents(string: remoteTrustProfileBase)!
		probe.queryItems = [URLQueryItem(name: "ping", value: "1")]
		var req = URLRequest(url: probe.url!, timeoutInterval: 6)
		req.httpMethod = "HEAD"
		req.cachePolicy = .reloadIgnoringLocalCacheData
		URLSession.shared.dataTask(with: req) { _, response, _ in
			if let http = response as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
				DispatchQueue.main.async { completion(openURL) }
				return
			}
			// HEAD 不可用时再试 GET ping（服务端返回极短文本，不是 mobileconfig）
			var getReq = URLRequest(url: probe.url!, timeoutInterval: 6)
			getReq.httpMethod = "GET"
			getReq.cachePolicy = .reloadIgnoringLocalCacheData
			URLSession.shared.dataTask(with: getReq) { data, response2, _ in
				if let http = response2 as? HTTPURLResponse,
				   (200..<300).contains(http.statusCode),
				   let data,
				   !data.isEmpty {
					// 若误拿到了 PKCS7/描述文件（旧服务端），仍打开直链，勿用这份缓存 URL
					let looksProfile = data.count > 4 && data[0] == 0x30
					if !looksProfile {
						DispatchQueue.main.async { completion(openURL) }
						return
					}
				}
				if let http = response2 as? HTTPURLResponse, (200..<400).contains(http.statusCode) {
					DispatchQueue.main.async { completion(openURL) }
					return
				}
				Self.prepareLocalHTTPTrustProfileURL(completion: completion)
			}.resume()
		}.resume()
	}
	
	private static func prepareLocalHTTPTrustProfileURL(completion: @escaping (URL?) -> Void) {
		guard let data = makeMobileconfigData() else {
			DispatchQueue.main.async { completion(nil) }
			return
		}
		LocalInstallProfileServer.shared.serve(mobileconfig: data) { url in
			DispatchQueue.main.async { completion(url) }
		}
	}
	
	static func stopTrustProfileServer() {
		LocalInstallProfileServer.shared.stop()
	}
}

/// 短生命周期 HTTP：离线兜底，提供未签名 .mobileconfig。
private final class LocalInstallProfileServer {
	static let shared = LocalInstallProfileServer()
	
	private var server: GCDHTTPMiniServer?
	static let profilePath = "/PlayableSign-LocalInstall.mobileconfig"
	
	func serve(mobileconfig data: Data, completion: @escaping (URL?) -> Void) {
		server?.stop()
		let port = Int.random(in: 8760...8890)
		// 端口每次随机，等价于 UDID 的 sid，避免重复打开同一 URL 不弹窗
		let s = GCDHTTPMiniServer(port: port, profileData: data, profilePath: Self.profilePath)
		server = s
		do {
			try s.start()
			let stamp = Int(Date().timeIntervalSince1970 * 1000)
			completion(URL(string: "http://127.0.0.1:\(port)\(Self.profilePath)?t=\(stamp)"))
		} catch {
			completion(nil)
		}
	}
	
	func stop() {
		server?.stop()
		server = nil
	}
}

/// 极简 HTTP/1.1，只响应描述文件下载。
private final class GCDHTTPMiniServer {
	private let port: Int
	private let profileData: Data
	private let profilePath: String
	private var source: DispatchSourceRead?
	private var fd: Int32 = -1
	
	init(port: Int, profileData: Data, profilePath: String) {
		self.port = port
		self.profileData = profileData
		self.profilePath = profilePath
	}
	
	func start() throws {
		fd = socket(AF_INET, SOCK_STREAM, 0)
		guard fd >= 0 else { throw POSIXError(.EIO) }
		var yes: Int32 = 1
		setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
		
		var addr = sockaddr_in()
		addr.sin_family = sa_family_t(AF_INET)
		addr.sin_port = in_port_t(UInt16(port).bigEndian)
		addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
		
		let bindOk: Int32 = withUnsafePointer(to: &addr) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
				bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
			}
		}
		guard bindOk == 0 else { throw POSIXError(.EADDRINUSE) }
		guard listen(fd, 4) == 0 else { throw POSIXError(.EIO) }
		
		let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
		src.setEventHandler { [weak self] in
			self?.acceptOnce()
		}
		src.resume()
		source = src
	}
	
	func stop() {
		source?.cancel()
		source = nil
		if fd >= 0 {
			close(fd)
			fd = -1
		}
	}
	
	private func acceptOnce() {
		var addr = sockaddr_in()
		var len = socklen_t(MemoryLayout<sockaddr_in>.size)
		let client: Int32 = withUnsafeMutablePointer(to: &addr) {
			$0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
				accept(fd, $0, &len)
			}
		}
		guard client >= 0 else { return }
		
		var reqBuf = [UInt8](repeating: 0, count: 4096)
		let n = read(client, &reqBuf, reqBuf.count)
		let req = n > 0 ? String(bytes: reqBuf.prefix(n), encoding: .utf8) ?? "" : ""
		let path = Self.requestPath(from: req)
		
		let body: Data
		var header: String
		if path == profilePath || path == "/" {
			body = profileData
			header = "HTTP/1.1 200 OK\r\n"
			header += "Content-Type: application/x-apple-aspen-config\r\n"
			header += "Content-Disposition: attachment; filename=\"PlayableSign-LocalInstall.mobileconfig\"\r\n"
			header += "Content-Length: \(body.count)\r\n"
			header += "Connection: close\r\n\r\n"
		} else {
			body = Data("Not Found".utf8)
			header = "HTTP/1.1 404 Not Found\r\n"
			header += "Content-Type: text/plain\r\n"
			header += "Content-Length: \(body.count)\r\n"
			header += "Connection: close\r\n\r\n"
		}
		
		let headerData = Data(header.utf8)
		_ = headerData.withUnsafeBytes { write(client, $0.baseAddress!, headerData.count) }
		_ = body.withUnsafeBytes { write(client, $0.baseAddress!, body.count) }
		close(client)
		
		DispatchQueue.global().asyncAfter(deadline: .now() + 45) { [weak self] in
			self?.stop()
		}
	}
	
	private static func requestPath(from request: String) -> String {
		let first = request.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: true).first
			?? Substring(request)
		let parts = first.split(separator: " ")
		guard parts.count >= 2 else { return "/" }
		let raw = String(parts[1])
		if let q = raw.firstIndex(of: "?") {
			return String(raw[..<q])
		}
		return raw
	}
	
	deinit { stop() }
}
