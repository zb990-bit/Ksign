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
	
	private let _name: String = "Feather"
	private let _logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ksign", category: "Storage")
	
	init(inMemory: Bool = false) {
		container = NSPersistentContainer(name: _name)
		
		if inMemory {
			if let description = container.persistentStoreDescriptions.first {
				description.url = URL(fileURLWithPath: "/dev/null")
			}
		}
		
		if let error = _loadStoresSync() {
			_logger.error("Core Data load failed: \(error.localizedDescription, privacy: .public)")
			if !inMemory {
				_recoverPersistentStore()
				if let retryError = _loadStoresSync() {
					_logger.error("Core Data retry failed: \(retryError.localizedDescription, privacy: .public). Falling back to in-memory.")
					_fallbackToInMemoryStore()
					_ = _loadStoresSync()
				}
			}
		}
		
		container.viewContext.automaticallyMergesChangesFromParent = true
	}
	
	private func _loadStoresSync() -> NSError? {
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
	
	private func _recoverPersistentStore() {
		for description in container.persistentStoreDescriptions {
			guard let url = description.url else { continue }
			do {
				try container.persistentStoreCoordinator.destroyPersistentStore(at: url, type: .sqlite)
				_logger.notice("Destroyed persistent store at \(url.path, privacy: .public)")
			} catch {
				_logger.error("Failed to destroy store: \(error.localizedDescription, privacy: .public)")
				try? FileManager.default.removeItem(at: url)
				let wal = URL(fileURLWithPath: url.path + "-wal")
				let shm = URL(fileURLWithPath: url.path + "-shm")
				try? FileManager.default.removeItem(at: wal)
				try? FileManager.default.removeItem(at: shm)
			}
		}
	}
	
	private func _fallbackToInMemoryStore() {
		if let description = container.persistentStoreDescriptions.first {
			description.url = URL(fileURLWithPath: "/dev/null")
		}
	}
	
	var context: NSManagedObjectContext {
		container.viewContext
	}
	
	func saveContext() {
        DispatchQueue.main.async {
            if self.context.hasChanges {
                try? self.context.save()
            }
        }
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
