//
//  TabRouter.swift
//  Ksign
//
//  Switch main tabs (and Library segment) from anywhere via NotificationCenter + UIKit fallback.
//

import Foundation
import UIKit

enum TabRouter {
	static let selectTabNotification = Notification.Name("ksign.selectTab")

	static func select(_ tab: TabEnum, librarySegment: Int? = nil) {
		var info: [AnyHashable: Any] = ["tab": tab.rawValue]
		if let librarySegment {
			info["librarySegment"] = librarySegment
		}
		DispatchQueue.main.async {
			NotificationCenter.default.post(
				name: selectTabNotification,
				object: nil,
				userInfo: info
			)
			_selectTabBarIndex(for: tab)
		}
	}

	private static func _selectTabBarIndex(for tab: TabEnum) {
		guard let index = TabEnum.defaultTabs.firstIndex(of: tab) else { return }
		for scene in UIApplication.shared.connectedScenes {
			guard let windowScene = scene as? UIWindowScene else { continue }
			for window in windowScene.windows {
				if let tabBar = window.rootViewController?.ksign_findTabBarController() {
					tabBar.selectedIndex = index
					return
				}
			}
		}
	}
}

private extension UIViewController {
	func ksign_findTabBarController() -> UITabBarController? {
		if let tab = self as? UITabBarController {
			return tab
		}
		for child in children {
			if let tab = child.ksign_findTabBarController() {
				return tab
			}
		}
		if let presented = presentedViewController {
			return presented.ksign_findTabBarController()
		}
		return nil
	}
}
