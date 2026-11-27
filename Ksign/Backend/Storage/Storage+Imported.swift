//
//  Storage+Imported.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import CoreData
import UIKit.UIImpactFeedbackGenerator

// MARK: - Class extension: Imported Apps
extension Storage {
	func addImported(
		uuid: String,
		source: URL? = nil,
		
		appName: String? = nil,
		appIdentifier: String? = nil,
		appVersion: String? = nil,
		appIcon: String? = nil,
		
		completion: @escaping (Error?) -> Void
	) {
		let work = {
			let generator = UIImpactFeedbackGenerator(style: .light)
			
			let new = Imported(context: self.context)
			
			new.uuid = uuid
			new.source = source
			new.date = Date()
			new.identifier = appIdentifier
			new.name = appName
			new.icon = appIcon
			new.version = appVersion
			
			if self.context.hasChanges {
				try? self.context.save()
			}
			generator.impactOccurred()
			completion(nil)
		}
		
		// viewContext 必须在主线程插入。
		// 注意：调用方若已在 main.sync 中，必须走同步分支，不可再 async（iOS 16 易丢回调）。
		if Thread.isMainThread {
			work()
		} else {
			DispatchQueue.main.sync(execute: work)
		}
	}
}
