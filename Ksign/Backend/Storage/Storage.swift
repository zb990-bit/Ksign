//
//  Persistence.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import CoreData
import OSLog

// MARK: - Class
final class Storage: ObservableObject {
	static let shared = Storage()
	let container: NSPersistentContainer
	let isStoreAvailable: Bool
	
	private let _logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ksign", category: "Storage")
	
	init(inMemory: Bool = false) {
		let persistent = NSPersistentContainer(name: "Feather")
		if inMemory {
			persistent.persistentStoreDescriptions.first?.type = NSInMemoryStoreType
		} else {
			for description in persistent.persistentStoreDescriptions {
				description.shouldMigrateStoreAutomatically = true
				description.shouldInferMappingModelAutomatically = true
			}
		}
		if let error = Self._loadStoresSync(persistent) {
			// A temporary view context keeps recovery UI alive. Never destroy the
			// existing user store (including its WAL) on a migration/load error.
			let recovery = NSPersistentContainer(name: "Feather")
			recovery.persistentStoreDescriptions.first?.type = NSInMemoryStoreType
			_ = Self._loadStoresSync(recovery)
			container = recovery
			isStoreAvailable = false
			_logger.error("Core Data load failed: \(error.localizedDescription, privacy: .public)")
		} else {
			container = persistent
			isStoreAvailable = true
		}
		
		container.viewContext.automaticallyMergesChangesFromParent = true
	}
	
	private static func _loadStoresSync(_ container: NSPersistentContainer) -> NSError? {
		var loadError: NSError?
		let group = DispatchGroup()
		group.enter()
		container.loadPersistentStores { _, error in
			loadError = error as NSError?
			group.leave()
		}
		group.wait()
		return loadError
	}
	
	var context: NSManagedObjectContext {
		container.viewContext
	}
	
	func saveContext() {
        DispatchQueue.main.async {
            if self.isStoreAvailable && self.context.hasChanges {
                try? self.context.save()
            }
        }
	}

	@MainActor
	func flushBeforeSelfUpdate() throws {
		guard isStoreAvailable else { throw NSError(domain: NSCocoaErrorDomain, code: NSPersistentStoreOpenError) }
		if context.hasChanges { try context.save() }
	}
	
	func clearContext<T: NSManagedObject>(request: NSFetchRequest<T>) {
		guard let resultRequest = request as? NSFetchRequest<NSFetchRequestResult> else {
			print("clear: unsupported fetch request type")
			return
		}
		let deleteRequest = NSBatchDeleteRequest(fetchRequest: resultRequest)
		do {
			_ = try context.execute(deleteRequest)
		} catch {
			print("clear: \(error.localizedDescription)")
		}
	}
    
    func countContent<T: NSManagedObject>(for type: T.Type) -> String {
        let request = T.fetchRequest()
        return "\((try? context.count(for: request)) ?? 0)"
    }
}
