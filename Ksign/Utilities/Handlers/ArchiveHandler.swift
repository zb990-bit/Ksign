//
//  ArchiveHandler.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Foundation
import UIKit.UIApplication
import Zip
import SwiftUI
import IDeviceSwift

final class ArchiveHandler: NSObject {
	@ObservedObject var viewModel: InstallerStatusViewModel
	
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private var _payloadUrl: URL?
	
	private var _app: AppInfoPresentable
	private let _uniqueWorkDir: URL
	
	init(app: AppInfoPresentable, viewModel: InstallerStatusViewModel) {
		self.viewModel = viewModel
		self._app = app
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherInstall_\(_uuid)", isDirectory: true)
		
		super.init()
	}
	
	func move() async throws {
		guard let appUrl = Storage.shared.getAppDirectory(for: _app) else {
			throw SigningFileHandlerError.appNotFound
		}
		
		let payloadUrl = _uniqueWorkDir.appendingPathComponent("Payload")
		let movedAppURL = payloadUrl.appendingPathComponent(appUrl.lastPathComponent)

		try _fileManager.createDirectoryIfNeeded(at: payloadUrl)
		
		try _fileManager.copyItem(at: appUrl, to: movedAppURL)
		_payloadUrl = payloadUrl
	}
	
	func archive() async throws -> URL {
		return try await Task.detached(priority: .background) { [self] in
			guard let payloadUrl = await self._payloadUrl else {
				throw SigningFileHandlerError.appNotFound
			}
			
			let zipUrl = self._uniqueWorkDir.appendingPathComponent("Archive.zip")
			let ipaUrl = self._uniqueWorkDir.appendingPathComponent("Archive.ipa")
			
			try await Zip.zipFiles(
				paths: [payloadUrl],
				zipFilePath: zipUrl,
				password: nil,
				compression: ZipCompression.allCases[ArchiveHandler.getCompressionLevel()],
				progress: { progress in
					
					Task { @MainActor in
						self.viewModel.packageProgress = progress
					}
				})
			
			try FileManager.default.moveItem(at: zipUrl, to: ipaUrl)
			return ipaUrl
		}.value
	}
	
	func moveToArchive(_ package: URL, shouldOpen: Bool = false) async throws -> URL? {
		let tags = OptionsManager.shared.options.effectiveIPAFilenameTags
		let certName = Storage.shared.getCertificate(from: _app)?.nickname
		let appendingString = Options.buildIPAFilename(
			tags: tags,
			name: _app.name,
			version: _app.version,
			bundleId: _app.identifier,
			certificate: certName
		)
		var dest = _fileManager.archives.appendingPathComponent(appendingString)
		
		// Same name without timestamp used to fail silently (try? moveItem) and
		// return the old path — overwrite, or fall back to a unique name.
		if _fileManager.fileExists(atPath: dest.path) {
			do {
				try _fileManager.removeItem(at: dest)
			} catch {
				dest = _uniqueArchiveURL(beside: dest)
			}
		}
		
		try _fileManager.moveItem(at: package, to: dest)
		
		if shouldOpen {
			await MainActor.run {
				if let url = FileManager.default.archives.toSharedDocumentsURL() {
					UIApplication.open(url)
				}
			}
		}
		
		return dest
	}
	
	private func _uniqueArchiveURL(beside preferred: URL) -> URL {
		let dir = preferred.deletingLastPathComponent()
		let stem = preferred.deletingPathExtension().lastPathComponent
		let ext = preferred.pathExtension
		for i in 2...99 {
			let candidate = dir.appendingPathComponent("\(stem) (\(i)).\(ext)")
			if !_fileManager.fileExists(atPath: candidate.path) {
				return candidate
			}
		}
		return dir.appendingPathComponent("\(stem)_\(Int(Date().timeIntervalSince1970)).\(ext)")
	}
	
	static func getCompressionLevel() -> Int {
		UserDefaults.standard.integer(forKey: "Feather.compressionLevel")
	}
}
