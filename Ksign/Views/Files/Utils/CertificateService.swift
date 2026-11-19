//
//  CertificateService.swift
//  Ksign
//
//  Created by Nagata Asami on 5/22/25.
//

import Foundation
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation
import Zip
import NimbleViews
import ZsignC

final class CertificateService {
    
    // MARK: - Shared Instance
    static let shared = CertificateService()
    private init() {}

	/// Keep package-import session alive across sequential password alerts.
	fileprivate var activePackageSession: CertificatePackageImportSession?
    
    // MARK: - Import Result
    enum ImportResult {
        case success(String)
        case failure(ImportError)
    }
    
    enum ImportError: LocalizedError {
        case invalidFile
        case invalidFileFormat
        case missingProvisionData
        case missingCertificateData
        case invalidPassword
        case multipleProvisionFiles
        case noProvisionFile
        case importFailed(String)
        
        var errorDescription: String? {
            switch self {
            case .invalidFile:
                return "Invalid or inaccessible file"
            case .invalidFileFormat:
                return "Invalid file format"
            case .missingProvisionData:
                return "Missing provisioning profile data"
            case .missingCertificateData:
                return "Missing certificate data"
            case .invalidPassword:
                return "Invalid certificate password"
            case .multipleProvisionFiles:
                return "Multiple .mobileprovision files found. Please import certificate using the Settings > Certificates section."
            case .noProvisionFile:
                return "No .mobileprovision file found in the same directory"
            case .importFailed(let message):
                return "Failed to import certificate: \(message)"
            }
        }
    }
    
    // MARK: - Public Methods
    
    /// Finds the first (and only) .mobileprovision file in the same directory as the given .p12
    func findProvisionFile(near p12File: FileItem) -> Result<FileItem, ImportError> {
        guard p12File.isP12Certificate else { return .failure(.invalidFile) }
        let directory = p12File.url.deletingLastPathComponent()
        let fileManager = FileManager.default
        do {
            let directoryContents = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            let provisionFiles = directoryContents.filter { url in
                url.pathExtension.lowercased() == "mobileprovision"
            }
            if provisionFiles.isEmpty { return .failure(.noProvisionFile) }
            if provisionFiles.count > 1 { return .failure(.multipleProvisionFiles) }
            let provisionURL = provisionFiles[0]
            let resourceValues = try provisionURL.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .isDirectoryKey])
            let provisionFile = FileItem(
                name: provisionURL.lastPathComponent,
                url: provisionURL,
                size: Int64(resourceValues.fileSize ?? 0),
                creationDate: resourceValues.creationDate,
                isDirectory: resourceValues.isDirectory ?? false
            )
            return .success(provisionFile)
        } catch {
            return .failure(.importFailed(error.localizedDescription))
        }
    }
    
    func importP12Certificate(p12File: FileItem, provisionFile: FileItem, password: String, completion: @escaping (ImportResult) -> Void) {
        guard FR.checkPasswordForCertificate(
            for: p12File.url,
            with: password,
            using: provisionFile.url
        ) else {
            completion(.failure(.invalidPassword))
            return
        }
        
        FR.handleCertificateFiles(
            p12URL: p12File.url,
            provisionURL: provisionFile.url,
            p12Password: password,
            certificateName: p12File.name.replacingOccurrences(of: ".p12", with: "")
        ) { error in
            if let error = error {
                completion(.failure(.importFailed(error.localizedDescription)))
            } else {
                completion(.success("Certificate imported successfully"))
            }
        }
    }

	// MARK: - Certificate ZIP package

	/// ZIP that looks like a signing-cert package (has .p12 + .mobileprovision, not an IPA).
	func isCertificatePackageZIP(_ url: URL) -> Bool {
		guard url.pathExtension.lowercased() == "zip" else { return false }
		guard let archive = try? Archive(url: url, accessMode: .read) else { return false }

		var hasP12 = false
		var hasProvision = false
		var hasIPAPayload = false

		for entry in archive {
			let lower = entry.path.lowercased()
			if lower.hasSuffix(".p12") { hasP12 = true }
			if lower.hasSuffix(".mobileprovision") { hasProvision = true }
			if lower.hasPrefix("payload/") || lower.contains("/payload/") {
				hasIPAPayload = true
			}
		}
		return hasP12 && hasProvision && !hasIPAPayload
	}

	/// Extract cert ZIP → prompt P12 passwords → import matched pairs → show summary.
	func importCertificatePackage(from zipURL: URL, completion: (() -> Void)? = nil) {
		DispatchQueue.global(qos: .userInitiated).async {
			let workDir = FileManager.default.temporaryDirectory
				.appendingPathComponent("CertPackage-\(UUID().uuidString)", isDirectory: true)
			do {
				try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
				// Always ZIPFoundation here: Chinese filenames in cert ZIPs break Zip/minizip on some devices.
				try self.extractCertificateZIP(zipURL, to: workDir)
				let collected = try self.collectCertFilesNormalized(in: workDir)

				guard !collected.p12.isEmpty else {
					try? FileManager.default.removeItem(at: workDir)
					DispatchQueue.main.async {
						UIAlertController.showAlertWithOk(
							title: "证书错误",
							message: "未发现 P12 / 描述文件"
						)
						completion?()
					}
					return
				}

				DispatchQueue.main.async {
					let session = CertificatePackageImportSession(
						workDir: workDir,
						p12Items: collected.p12,
						provisionItems: collected.provisions,
						completion: {
							CertificateService.shared.activePackageSession = nil
							completion?()
						}
					)
					CertificateService.shared.activePackageSession = session
					session.start()
				}
			} catch {
				try? FileManager.default.removeItem(at: workDir)
				DispatchQueue.main.async {
					UIAlertController.showAlertWithOk(
						title: "证书错误",
						message: error.localizedDescription
					)
					completion?()
				}
			}
		}
	}

	/// Cert packages: prefer ZIPFoundation (UTF-8 entry names). Fallback to Zip if needed.
	private func extractCertificateZIP(_ zipURL: URL, to destination: URL) throws {
		do {
			guard let archive = Archive(url: zipURL, accessMode: .read) else {
				throw ImportError.invalidFileFormat
			}
			for entry in archive {
				if entry.type == .directory { continue }
				let name = (entry.path as NSString).lastPathComponent
				guard !name.isEmpty, name != "." , name != ".." else { continue }
				let out = destination.appendingPathComponent(name)
				_ = try archive.extract(entry, to: out)
			}
		} catch {
			try Zip.unzipFile(zipURL, destination: destination, overwrite: true, password: nil, progress: nil)
		}
	}

	fileprivate struct NamedCertFile {
		let displayName: String
		let url: URL
	}

	/// Flatten + copy to ASCII-safe temp names so OpenSSL BIO_new_file never chokes on CJK paths.
	private func collectCertFilesNormalized(in root: URL) throws -> (p12: [NamedCertFile], provisions: [NamedCertFile]) {
		var p12Raw: [URL] = []
		var provisionRaw: [URL] = []
		guard let enumerator = FileManager.default.enumerator(
			at: root,
			includingPropertiesForKeys: [.isRegularFileKey],
			options: [.skipsHiddenFiles]
		) else {
			return ([], [])
		}
		for case let url as URL in enumerator {
			let ext = url.pathExtension.lowercased()
			if ext == "p12" { p12Raw.append(url) }
			if ext == "mobileprovision" { provisionRaw.append(url) }
		}
		p12Raw.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
		provisionRaw.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }

		let safeDir = root.appendingPathComponent("_safe", isDirectory: true)
		try FileManager.default.createDirectory(at: safeDir, withIntermediateDirectories: true)

		func normalize(_ urls: [URL], prefix: String, ext: String) throws -> [NamedCertFile] {
			try urls.enumerated().map { idx, src in
				let display = src.lastPathComponent
				let dest = safeDir.appendingPathComponent(String(format: "%@-%02d.%@", prefix, idx, ext))
				if FileManager.default.fileExists(atPath: dest.path) {
					try FileManager.default.removeItem(at: dest)
				}
				try FileManager.default.copyItem(at: src, to: dest)
				return NamedCertFile(displayName: display, url: dest)
			}
		}

		return (
			try normalize(p12Raw, prefix: "cert", ext: "p12"),
			try normalize(provisionRaw, prefix: "prov", ext: "mobileprovision")
		)
	}
}

// MARK: - Package import session (sequential password prompts)

private final class CertificatePackageImportSession {
	private struct Issue {
		let fileName: String
		let reason: String
	}

	private let workDir: URL
	private let p12Items: [CertificateService.NamedCertFile]
	private var provisionItems: [CertificateService.NamedCertFile]
	private let completion: (() -> Void)?

	private var importedCount = 0
	private var unmatched: [Issue] = []
	private var skipped: [Issue] = []
	private var index = 0

	init(
		workDir: URL,
		p12Items: [CertificateService.NamedCertFile],
		provisionItems: [CertificateService.NamedCertFile],
		completion: (() -> Void)?
	) {
		self.workDir = workDir
		self.p12Items = p12Items
		self.provisionItems = provisionItems
		self.completion = completion
	}

	func start() {
		// Warm OpenSSL CMS path (same workaround as manual cert import).
		if let firstProv = provisionItems.first {
			password_check_fix(firstProv.url.path)
			password_check_fix_free(firstProv.url.path)
		}
		processNext()
	}

	private func processNext() {
		guard index < p12Items.count else {
			finish()
			return
		}
		let item = p12Items[index]
		let total = p12Items.count
		let title = total > 1 ? "P12 密码（\(index + 1)/\(total)）" : "P12 密码"

		UIAlertController.showAlertWithTextBox(
			title: title,
			message: "输入 \(item.displayName) 的导出密码",
			textFieldPlaceholder: .localized("Password"),
			textFieldText: "",
			submit: .localized("Import"),
			cancel: .localized("Cancel"),
			isSecure: true,
			onSubmit: { [weak self] password in
				self?.handlePassword(password, for: item)
			},
			onCancel: { [weak self] in
				guard let self else { return }
				self.skipped.append(Issue(fileName: item.displayName, reason: "用户取消"))
				self.index += 1
				self.processNext()
			}
		)
	}

	private func handlePassword(_ password: String, for item: CertificateService.NamedCertFile) {
		// Prefer the same path as Settings → Save (includes OpenSSL warm-up when provision exists).
		let passwordOK: Bool = {
			if let prov = provisionItems.first {
				return FR.checkPasswordForCertificate(for: item.url, with: password, using: prov.url)
			}
			return p12_password_check(item.url.path, password)
		}()

		guard passwordOK else {
			skipped.append(Issue(fileName: item.displayName, reason: "P12 密码错误"))
			index += 1
			processNext()
			return
		}

		var matchedIndex: Int?
		for (i, prov) in provisionItems.enumerated() {
			if FR.p12MatchesProvision(p12URL: item.url, password: password, provisionURL: prov.url) {
				matchedIndex = i
				break
			}
		}
		if matchedIndex == nil, provisionItems.count == 1 {
			matchedIndex = 0
		}

		guard let idx = matchedIndex else {
			skipped.append(Issue(fileName: item.displayName, reason: "未找到匹配的描述文件"))
			index += 1
			processNext()
			return
		}

		let provision = provisionItems.remove(at: idx)
		let nickname = (item.displayName as NSString).deletingPathExtension

		FR.handleCertificateFiles(
			p12URL: item.url,
			provisionURL: provision.url,
			p12Password: password,
			certificateName: nickname
		) { [weak self] error in
			DispatchQueue.main.async {
				guard let self else { return }
				if let error {
					self.skipped.append(Issue(fileName: item.displayName, reason: error.localizedDescription))
				} else {
					self.importedCount += 1
				}
				self.index += 1
				self.processNext()
			}
		}
	}

	private func finish() {
		for prov in provisionItems {
			unmatched.append(Issue(
				fileName: prov.displayName,
				reason: "描述文件里的 DeveloperCertificates 与已导入的任何一张 P12 都不匹配，请先导入对应的 P12"
			))
		}

		if unmatched.isEmpty && skipped.isEmpty {
			UIAlertController.showAlertWithOk(
				title: .localized("Success"),
				message: "导入证书 \(importedCount) 张"
			)
		} else {
			var summaryParts: [String] = []
			if !unmatched.isEmpty {
				summaryParts.append("描述文件未匹配 \(unmatched.count) 份")
			}
			if !skipped.isEmpty {
				summaryParts.append("跳过 \(skipped.count) 项")
			}
			let header = summaryParts.joined(separator: "，")
			let details = (unmatched + skipped)
				.map { "\($0.fileName): \($0.reason)" }
				.joined(separator: "\n")
			UIAlertController.showAlertWithOk(
				title: "证书错误",
				message: "\(header)\n\n\(details)"
			)
		}

		try? FileManager.default.removeItem(at: workDir)
		completion?()
	}
}

// MARK: - Extensions

extension UTType {
    static var ksign: UTType {
        UTType(exportedAs: "nya.asami.ksign.cert")
    }
}
