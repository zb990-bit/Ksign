//
//  IPAHandler.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import Foundation
import Zip
import ZIPFoundation
import SwiftUI
import SWCompression
import Foundation.NSByteCountFormatter

final class AppFileHandler: NSObject, @unchecked Sendable {
	private let _fileManager = FileManager.default
	private let _uuid = UUID().uuidString
	private let _uniqueWorkDir: URL
	var uniqueWorkDirPayload: URL?

	private var _ipa: URL
	private let _install: Bool
	private let _download: Download?
	private var _lastProgressUpdate: TimeInterval = -.infinity
	
	init(
		file ipa: URL,
		install: Bool = false,
		download: Download? = nil
	) {
		self._ipa = ipa
		self._install = install
		self._download = download
		self._uniqueWorkDir = _fileManager.temporaryDirectory
			.appendingPathComponent("FeatherImport_\(_uuid)", isDirectory: true)
		
		super.init()
		print("Import initiated for: \(_ipa.lastPathComponent) with ID: \(_uuid)")
	}

	/// 供串行 GCD 队列调用：全程同步，避免 iOS 16 上 Task+信号量不可靠
	func performImportSync() throws -> String? {
		try copySync()
		try extractSync()
		if let download = _download {
			DispatchQueue.main.async {
				guard !download.isTerminal else { return }
				download.packagePhase = .importing
			}
		}
		try moveSync()
		let bundleId = try addToDatabaseSync()
		try? cleanSync()
		return bundleId
	}
	
	func copy() async throws {
		try copySync()
	}

	func copySync() throws {
		try _fileManager.createDirectoryIfNeeded(at: _uniqueWorkDir)
		
		let destinationURL = _uniqueWorkDir.appendingPathComponent(_ipa.lastPathComponent)

		try _fileManager.removeFileIfNeeded(at: destinationURL)
		
		try _fileManager.copyItem(at: _ipa, to: destinationURL)
		_ipa = destinationURL
		print("[\(_uuid)] File copied to: \(_ipa.path)")
	}
	
	func extract() async throws {
		try extractSync()
	}

	func extractSync() throws {
		Zip.addCustomFileExtension("ipa")
		Zip.addCustomFileExtension("tipa")
		
		if let download = _download {
			DispatchQueue.main.async {
				guard !download.isTerminal else { return }
				download.packagePhase = .extracting
			}
		}
		let library = UserDefaults.standard.string(forKey: "Feather.extractionLibrary") ?? "Zip"
		
		do {
			if library == "ZIPFoundation" {
				try _ZIPFoundation()
			} else {
				try _Zip()
			}
			_publishExtractionProgress(1, force: true)
			uniqueWorkDirPayload = _uniqueWorkDir.appendingPathComponent("Payload")
		} catch {
			print("[\(_uuid)] Extraction error: \(error.localizedDescription)")
			throw error
		}
	}
	
	private func _Zip() throws {
		try Zip.unzipFile(
			_ipa,
			destination: _uniqueWorkDir,
			overwrite: true,
			password: nil,
			progress: { progress in
				self._publishExtractionProgress(progress)
			}
		)
	}
	
	private func _ZIPFoundation() throws {
		let archive = try Archive(url: _ipa, accessMode: .read)
		let entries = Array(archive)
		let totalEntries = max(entries.count, 1)
		
		for (index, entry) in entries.enumerated() {
			let destinationPath = _uniqueWorkDir.appendingPathComponent(entry.path)
			switch entry.type {
			case .directory:
				try _fileManager.createDirectory(at: destinationPath, withIntermediateDirectories: true)
			default:
				let parent = destinationPath.deletingLastPathComponent()
				try _fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
				try archive.extract(entry, to: destinationPath)
			}
			_publishExtractionProgress(Double(index + 1) / Double(totalEntries))
		}
	}
	
	private func _publishExtractionProgress(_ progress: Double, force: Bool = false) {
		guard let download = _download else { return }
		let now = ProcessInfo.processInfo.systemUptime
		guard force || (progress < 1 && now - _lastProgressUpdate >= 0.1) else { return }
		_lastProgressUpdate = now
		DispatchQueue.main.async {
			guard !download.isTerminal, download.packagePhase == .extracting else { return }
			download.unpackageProgress = progress
			DownloadManager.shared.objectWillChange.send()
			if #available(iOS 26.0, *) {
				BackgroundTaskManager.shared.updateProgress(for: download.id, progress: download.overallProgress)
			}
		}
	}
	
	func move() async throws {
		try moveSync()
	}

	func moveSync() throws {
		guard let payloadURL = uniqueWorkDirPayload else {
			throw ImportedFileHandlerError.payloadNotFound
		}
		
		let destinationURL = _directoryURL()
		
		guard _fileManager.fileExists(atPath: payloadURL.path) else {
			throw ImportedFileHandlerError.payloadNotFound
		}
		
		try _fileManager.moveItem(at: payloadURL, to: destinationURL)
		print("[\(_uuid)] Moved Payload to: \(destinationURL.path)")
		
		try? _fileManager.removeItem(at: _uniqueWorkDir)
	}
	
	func addToDatabase() async throws {
		_ = try addToDatabaseSync()
	}

	func addToDatabaseSync() throws -> String? {
		let app = _directoryURL()
		
		guard let appUrl = _fileManager.getPath(in: app, for: "app") else {
			throw ImportedFileHandlerError.payloadNotFound
		}
		
		let bundle = Bundle(url: appUrl)
		let uuid = _uuid
		let appName = bundle?.name
		let appIdentifier = bundle?.bundleIdentifier
		let appVersion = bundle?.version
		let appIcon = bundle?.iconFileName

		let runInsert = {
			Storage.shared.addImported(
				uuid: uuid,
				appName: appName,
				appIdentifier: appIdentifier,
				appVersion: appVersion,
				appIcon: appIcon
			) { _ in
				print("[\(uuid)] Added to database name=\(appName ?? "nil") id=\(appIdentifier ?? "nil")")
				NotificationCenter.default.post(
					name: .featherDidImportApp,
					object: nil,
					userInfo: ["uuid": uuid]
				)
			}
		}

		// Core Data viewContext：在主线程同步写入，避免 iOS 16 异步 continuation 丢回调
		if Thread.isMainThread {
			runInsert()
		} else {
			DispatchQueue.main.sync(execute: runInsert)
		}
		return appIdentifier
	}
	
	private func _directoryURL() -> URL {
		_fileManager.unsigned(_uuid)
	}
	
	func clean() async throws {
		try cleanSync()
	}

	func cleanSync() throws {
		try _fileManager.removeFileIfNeeded(at: _uniqueWorkDir)
	}
}

extension Notification.Name {
	static let featherDidImportApp = Notification.Name("Feather.didImportApp")
	static let featherDidFinishPackageHandling = Notification.Name("Feather.didFinishPackageHandling")
}

enum ImportedFileHandlerError: Error, CustomStringConvertible {
	case payloadNotFound
	case notEnoughDiskSpace(needed: Int64, available: Int64)
	case extractionFailed
	case zipLibraryNotAvailable
	
	var description: String {
		switch self {
		case .payloadNotFound:
			return "No Payload folder was found in the archive. The file may be corrupted."
		case .notEnoughDiskSpace(let needed, let available):
			let neededStr = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
			let availableStr = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
			return "Not enough disk space. Needed: \(neededStr), Available: \(availableStr)"
		case .extractionFailed:
			return "Failed to extract the archive. The file may be corrupted."
		case .zipLibraryNotAvailable:
			return "Zip library is not available on this platform."
		}
	}
}
