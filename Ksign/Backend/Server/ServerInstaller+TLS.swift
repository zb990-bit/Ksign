//
//  Server+TLS.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import NIOSSL
import NIOTLS
import Vapor
import SystemConfiguration.CaptiveNetwork

// MARK: - Class extension: TLS/Setup
extension ServerInstaller {
	// MARK: Setup
	private static let env: Environment = {
		do {
			var env = try Environment.detect()
			try LoggingSystem.bootstrap(from: &env)
			return env
		} catch {
			return .production
		}
	}()
	
	static func setupApp(port: Int) throws -> Application {
		let app = Application(env)
		app.threadPool = .init(numberOfThreads: 1)
		
		// 国外/国内服务器：本机只起 HTTP 出 IPA；完全本地才挂 TLS（本机 .localhost 证书）
		if !ServerInstaller.usesExternalManifestServer() {
			_ = LocalInstallCertificateManager.ensureInstalled()
			if let tls = Self.tls() {
				app.http.server.configuration.tlsConfiguration = tls
			}
		}
		
		app.http.server.configuration.hostname = Self.sni
		app.http.server.configuration.tcpNoDelay = true
		app.http.server.configuration.address = .hostname("0.0.0.0", port: port)
		app.http.server.configuration.port = port
		app.routes.defaultMaxBodySize = "128mb"
		app.routes.caseInsensitive = false
		
		return app
	}
	
	// MARK: Files/IP
	/// Computed each install so Semi-Local / localhost toggles apply without restarting the app.
	static var sni: String {
		let localhost = "127.0.0.1"
		
		if usesExternalManifestServer() {
			return !ServerInstaller.getIPFix()
			? (getLocalAddress() ?? localhost)
			: localhost
		} else {
			// 完全本地：ASCII CN（playablesign.localhost），中文名只在 mobileconfig
			return LocalInstallCertificateManager.ensureInstalled()
				?? LocalInstallCertificateManager.hostName
		}
	}
	
	static func tls() -> TLSConfiguration? {
		// 完全本地优先用 LocalInstall 证书；外网模式不走本函数挂 TLS
		let crtURL: URL?
		let pemURL: URL?
		if !usesExternalManifestServer() {
			_ = LocalInstallCertificateManager.ensureInstalled()
			crtURL = LocalInstallCertificateManager.serverCrtURL
			pemURL = LocalInstallCertificateManager.serverPemURL
			if let crtURL, let pemURL,
			   FileManager.default.fileExists(atPath: crtURL.path),
			   FileManager.default.fileExists(atPath: pemURL.path) {
				return _makeTLS(crt: crtURL, pem: pemURL, ca: LocalInstallCertificateManager.caCrtURL)
			}
		}
		
		guard
			let crt = getUrl("server", ext: "crt"),
			let pem = getUrl("server", ext: "pem")
		else {
			return nil
		}
		return _makeTLS(crt: crt, pem: pem, ca: nil)
	}
	
	private static func _makeTLS(crt: URL, pem: URL, ca: URL?) -> TLSConfiguration? {
		do {
			var chain = try NIOSSLCertificate.fromPEMFile(crt.path).map {
				NIOSSLCertificateSource.certificate($0)
			}
			if let ca, FileManager.default.fileExists(atPath: ca.path),
			   let caCerts = try? NIOSSLCertificate.fromPEMFile(ca.path) {
				chain.append(contentsOf: caCerts.map { .certificate($0) })
			}
			return try TLSConfiguration.makeServerConfiguration(
				certificateChain: chain,
				privateKey: .privateKey(
					try NIOSSLPrivateKey(file: pem.path, format: .pem)
				)
			)
		} catch {
			print("TLS configuration failed: \(error)")
			return nil
		}
	}
	
	static func readCommonName() -> String? {
		if !usesExternalManifestServer() {
			_ = LocalInstallCertificateManager.ensureInstalled()
			if let s = try? String(contentsOf: LocalInstallCertificateManager.commonNameURL, encoding: .utf8)
				.trimmingCharacters(in: .whitespacesAndNewlines),
			   !s.isEmpty {
				return s
			}
		}
		guard let url = getUrl("commonName", ext: "txt") else {
			return nil
		}
		
		return try? String(contentsOf: url, encoding: .utf8)
			.trimmingCharacters(in: .whitespacesAndNewlines)
	}
}

extension ServerInstaller {
	static func getUrl(_ name: String, ext: String) -> URL? {
		let fileManager = FileManager.default
		
		let serverURL = URL.documentsDirectory.appendingPathComponent("App").appendingPathComponent("Server").appendingPathComponent("\(name).\(ext)")
		if fileManager.fileExists(atPath: serverURL.path) {
			return serverURL
		}
		
		let documentsURL = URL.documentsDirectory.appendingPathComponent("\(name).\(ext)")
		if fileManager.fileExists(atPath: documentsURL.path) {
			return documentsURL
		}
		
		let oldServerURL = URL.documentsDirectory.appendingPathComponent("Server").appendingPathComponent("\(name).\(ext)")
		if fileManager.fileExists(atPath: oldServerURL.path) {
			return oldServerURL
		}
		
		return Bundle.main.url(forResource: name, withExtension: ext)
	}
	
	static func getLocalAddress() -> String? {
		var address: String?
		var ifaddr: UnsafeMutablePointer<ifaddrs>?
		
		if getifaddrs(&ifaddr) == 0 {
			var ptr = ifaddr
			while ptr != nil {
				let interface = ptr!.pointee
				let addrFamily = interface.ifa_addr.pointee.sa_family
				
				if addrFamily == UInt8(AF_INET) {
					
					let name = String(cString: interface.ifa_name)
					if name == "en0" || name == "pdp_ip0" {
						
						var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
						if getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
									   &hostname, socklen_t(hostname.count),
									   nil, socklen_t(0), NI_NUMERICHOST) == 0 {
							address = String(cString: hostname)
						}
						
					}
				}
				ptr = ptr!.pointee.ifa_next
			}
			freeifaddrs(ifaddr)
		}
		
		return address
	}
}
