//
//  Storage+Shared.swift
//  Feather
//
//  Created by samara on 17.04.2025.
//

import CoreData

// MARK: - Class extension: Apps (Shared)
extension Storage {
	func getUuidDirectory(for app: AppInfoPresentable) -> URL? {
		guard let uuid = app.uuid else { return nil }
		return app.isSigned
		? FileManager.default.signed(uuid)
		: FileManager.default.unsigned(uuid)
	}
	
	func getAppDirectory(for app: AppInfoPresentable) -> URL? {
		guard let url = getUuidDirectory(for: app) else { return nil }
		return FileManager.default.getPath(in: url, for: "app")
	}
	
	func deleteApp(for app: AppInfoPresentable) {
		guard let object = app as? NSManagedObject else { return }
		deleteLibraryApps(with: [object.objectID])
	}

	func deleteLibraryApps(with ids: [NSManagedObjectID]) {
		var removedImports = Set<String>()
		var removedAny = false
		for id in Set(ids) {
			guard let object = try? context.existingObject(with: id),
				  object.managedObjectContext === context, !object.isDeleted,
				  let app = object as? AppInfoPresentable else { continue }
			let directory = getUuidDirectory(for: app)
			if !app.isSigned, let bundleId = app.identifier, !bundleId.isEmpty {
				removedImports.insert(bundleId)
			}
			context.delete(object)
			removedAny = true
			if let directory { try? FileManager.default.removeItem(at: directory) }
		}
		guard removedAny else { return }
		saveContext()
		// 签名件不参与下载完成态；删除已导入副本后仍要检查下载目录。
		for bundleId in removedImports {
			DownloadManager.shared.reconcileAfterDeletingImport(bundleId: bundleId)
		}
	}
	
	func getCertificate(from app: AppInfoPresentable) -> CertificatePair? {
		if let signed = app as? Signed {
			return signed.certificate
		}
		return nil
	}
}

// MARK: - Helpers
struct AnyApp: Identifiable {
	let base: AppInfoPresentable
	var archive: Bool = false
	var signAndInstall: Bool = false
	
	var id: String {
		base.uuid ?? UUID().uuidString
	}
}

protocol AppInfoPresentable {
	var name: String? { get }
	var version: String? { get }
	var identifier: String? { get }
	var date: Date? { get }
	var icon: String? { get }
	var uuid: String? { get }
	var isSigned: Bool { get }
	
}

extension Signed: AppInfoPresentable {
	var isSigned: Bool { true }
}

extension Imported: AppInfoPresentable {
	var isSigned: Bool { false }
}
