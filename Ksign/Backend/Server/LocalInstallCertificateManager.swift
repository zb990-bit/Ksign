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
	
	/// 通过临时本机 HTTP 打开描述文件（系统设置可接收）
	static func presentTrustProfile() {
		guard let data = makeMobileconfigData() else {
			UIAlertController.showAlertWithOk(
				title: .localized("SSL Certificates"),
				message: .localized("Failed to prepare local certificate.")
			)
			return
		}
		
		LocalInstallProfileServer.shared.serve(mobileconfig: data) { url in
			DispatchQueue.main.async {
				guard let url else {
					UIAlertController.showAlertWithOk(
						title: .localized("SSL Certificates"),
						message: .localized("Failed to start local profile server.")
					)
					return
				}
				UIApplication.shared.open(url, options: [:]) { ok in
					if !ok {
						UIAlertController.showAlertWithOk(
							title: .localized("SSL Certificates"),
							message: .localized("Unable to open certificate profile. Try again.")
						)
					} else {
						UIAlertController.showAlertWithOk(
							title: .localized("SSL Certificates"),
							message: .localized("After installing the profile, open Settings → General → About → Certificate Trust Settings and enable full trust for the local install certificate.")
						)
					}
				}
			}
		}
	}
}

/// 短生命周期 HTTP，仅用于把 .mobileconfig 交给系统安装。
private final class LocalInstallProfileServer {
	static let shared = LocalInstallProfileServer()
	
	private var server: GCDHTTPMiniServer?
	
	func serve(mobileconfig data: Data, completion: @escaping (URL?) -> Void) {
		server?.stop()
		let port = Int.random(in: 8760...8890)
		let s = GCDHTTPMiniServer(port: port, body: data, contentType: "application/x-apple-aspen-config")
		server = s
		do {
			try s.start()
			completion(URL(string: "http://127.0.0.1:\(port)/PlayableSign-LocalInstall.mobileconfig"))
		} catch {
			completion(nil)
		}
	}
}

/// 极简 HTTP/1.1（单次响应），避免为描述文件再拉 Vapor。
private final class GCDHTTPMiniServer {
	private let port: Int
	private let body: Data
	private let contentType: String
	private var source: DispatchSourceRead?
	private var fd: Int32 = -1
	
	init(port: Int, body: Data, contentType: String) {
		self.port = port
		self.body = body
		self.contentType = contentType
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
		guard listen(fd, 2) == 0 else { throw POSIXError(.EIO) }
		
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
		
		var req = [UInt8](repeating: 0, count: 2048)
		_ = read(client, &req, req.count)
		
		var header = "HTTP/1.1 200 OK\r\n"
		header += "Content-Type: \(contentType)\r\n"
		header += "Content-Length: \(body.count)\r\n"
		header += "Connection: close\r\n\r\n"
		let headerData = Data(header.utf8)
		_ = headerData.withUnsafeBytes { write(client, $0.baseAddress!, headerData.count) }
		_ = body.withUnsafeBytes { write(client, $0.baseAddress!, body.count) }
		close(client)
		
		// 给系统一点时间读完再关监听
		DispatchQueue.global().asyncAfter(deadline: .now() + 8) { [weak self] in
			self?.stop()
		}
	}
	
	deinit { stop() }
}
