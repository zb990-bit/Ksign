//
//  FR.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation.NSURL
import UIKit.UIImage
import Zsign
import ZsignC
import NimbleJSON
import AltSourceKit
import IDeviceSwift

enum FR {
	/// 串行解压/入库，避免 Zip 并发卡在 100% 且资料库串行错显
	private static let _packageImportGate = PackageImportGate()

	static func handlePackageFile(
		_ ipa: URL,
		download: Download? = nil,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			// 进入排队即显示解压态，避免多任务时一直停在「下载 100%」
			if let download {
				await MainActor.run {
					if download.unpackageProgress <= 0 {
						download.unpackageProgress = 0.01
						DownloadManager.shared.objectWillChange.send()
					}
				}
			}
			do {
				try await _packageImportGate.run {
					let handler = AppFileHandler(file: ipa, download: download)
					do {
						try await handler.copy()
						try await handler.extract()
						try await handler.move()
						try await handler.addToDatabase()
						try? await handler.clean()
					} catch {
						try? await handler.clean()
						throw error
					}
				}
				await MainActor.run {
					completion(nil)
				}
			} catch {
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func signPackageFile(
		_ app: AppInfoPresentable,
		using options: Options,
		icon: UIImage?,
		certificate: CertificatePair?,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = SigningHandler(app: app, options: options)
			if !options.onlyModify {
				handler.appCertificate = certificate
			}
			handler.appIcon = icon
			
			do {
				try await handler.copy()
				try await handler.modify()
                try? await handler.clean()
				
				await MainActor.run {
					completion(nil)
				}
			} catch {
				try? await handler.clean()
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	static func handleCertificateFiles(
		p12URL: URL,
		provisionURL: URL,
		p12Password: String,
		certificateName: String,
		completion: @escaping (Error?) -> Void
	) {
		Task.detached {
			let handler = CertificateFileHandler(
				key: p12URL,
				provision: provisionURL,
				password: p12Password,
				nickname: certificateName.isEmpty ? nil : certificateName
			)
			
			do {
				try await handler.copy()
				try await handler.addToDatabase()
				await MainActor.run {
					completion(nil)
				}
			} catch {
				await MainActor.run {
					completion(error)
				}
			}
		}
	}
	
	
	static func checkPasswordForCertificate(
		for key: URL,
		with password: String,
		using provision: URL
	) -> Bool {
		defer {
			password_check_fix_free(provision.path)
		}
		
		password_check_fix(provision.path)
		
		if (!p12_password_check(key.path, password)) {
			return false
		}
		
		return true
	}

	/// Password OK and P12 private key matches provision DeveloperCertificates.
	static func p12MatchesProvision(
		p12URL: URL,
		password: String,
		provisionURL: URL
	) -> Bool {
		guard p12_password_check(p12URL.path, password) else { return false }
		guard let certs = CertificateReader(provisionURL).decoded?.DeveloperCertificates, !certs.isEmpty else {
			return false
		}
		return p12_matches_any_certificate(p12URL.path, password, certs)
	}
	
	static func checkPasswordForCertificateData(
		p12Data: Data,
		provisionData: Data,
		password: String
	) -> Bool {
		let tempDir = FileManager.default.temporaryDirectory
		let tempP12 = tempDir.appendingPathComponent("temp_cert.p12")
		let tempProvision = tempDir.appendingPathComponent("temp_provision.mobileprovision")
		
		defer {
			try? FileManager.default.removeItem(at: tempP12)
			try? FileManager.default.removeItem(at: tempProvision)
		}
		
		do {
			try p12Data.write(to: tempP12)
			try provisionData.write(to: tempProvision)
			
			return checkPasswordForCertificate(for: tempP12, with: password, using: tempProvision)
		} catch {
			print("Error creating temporary files for password check: \(error)")
			return false
		}
	}
	
	static func movePairing(_ url: URL) {
		let fileManager = FileManager.default
		let dest = URL.documentsDirectory.appendingPathComponent("pairingFile.plist")

		try? fileManager.removeFileIfNeeded(at: dest)
		
		try? fileManager.copyItem(at: url, to: dest)
		
		HeartbeatManager.shared.start(true)
	}
	
	#if SERVER
	static func downloadSSLCertificates(
		from urlString: String,
		completion: @escaping (Bool) -> Void
	) {
		let generator = UINotificationFeedbackGenerator()
		generator.prepare()
		
		NBFetchService().fetch(from: urlString) { (result: Result<ServerPackModel, Error>) in
			switch result {
			case .success(let pack):
				do {
					let serverDir = URL.documentsDirectory.appendingPathComponent("App").appendingPathComponent("Server")
					let pemURL = serverDir.appendingPathComponent("server.pem")
					let crtURL = serverDir.appendingPathComponent("server.crt")
					let commonNameURL = serverDir.appendingPathComponent("commonName.txt")
					
					try FileManager.default.createDirectoryIfNeeded(at: serverDir)
					try pack.key.write(to: pemURL, atomically: true, encoding: .utf8)
					try pack.cert.write(to: crtURL, atomically: true, encoding: .utf8)
					try pack.info.domains.commonName.write(to: commonNameURL, atomically: true, encoding: .utf8)
					
					generator.notificationOccurred(.success)
					completion(true)
				} catch {
					completion(false)
				}
			case .failure(_):
				completion(false)
			}
		}
	}
	#endif
	
	static func handleSource(
		_ urlString: String,
		silent: Bool = false,
		competion: @escaping () -> Void
	) {
		guard let url = URL(string: urlString) else { return }

		Task.detached(priority: .userInitiated) {
			do {
				// 带上绑定 UDID，避免首次加源灌入「未解锁」缓存，之后又被覆盖
				let (data, payload) = try await ASRepositoryFetcher.fetchPayload(
					from: url,
					udid: BoundDeviceUDID.current,
					unlockCode: nil
				)
				let id = data.id ?? url.absoluteString

				await MainActor.run {
					if !Storage.shared.sourceExists(id) {
						Storage.shared.addSource(url, repository: data, id: id) { _ in
							// 立即灌入 ViewModel，避免返回应用商店仍空白直到杀进程
							SourcesViewModel.shared.applyPreloaded(data, for: url, payload: payload)
							Task {
								await SourcesViewModel.shared.fetchSources(
									Storage.shared.getSources(),
									refresh: true
								)
							}
							competion()
						}
					} else {
						if !silent {
							UIAlertController.showAlertWithOk(
								title: .localized("Error"),
								message: .localized("Repository already added.")
							)
						}
						competion()
					}
				}
			} catch {
				await MainActor.run {
					if !silent {
						UIAlertController.showAlertWithOk(
							title: .localized("Error"),
							message: error.localizedDescription
						)
					}
					competion()
				}
			}
		}
	}
}

private enum CertificateHandlerError: Error {
	case invalidCertificate
}

/// 保证同一时刻只解压/导入一个 IPA（Zip 库并发不安全）。
private actor PackageImportGate {
	func run(_ work: @Sendable () async throws -> Void) async throws {
		try await work()
	}
}
