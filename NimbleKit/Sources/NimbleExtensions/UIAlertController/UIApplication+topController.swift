//
//  UIApplication+topController.swift
//  Loader
//
//  Created by samara on 18.03.2025.
//

import UIKit.UIApplication

extension UIApplication {
	/// This belongs to https://stackoverflow.com/a/30858591
	public class func topViewController(controller: UIViewController? = nil) -> UIViewController? {
		let base = controller ?? _keyRootViewController()
		if let navigationController = base as? UINavigationController {
			return topViewController(controller: navigationController.visibleViewController)
		}
		if let tabController = base as? UITabBarController {
			if let selected = tabController.selectedViewController {
				return topViewController(controller: selected)
			}
		}
		if let presented = base?.presentedViewController {
			return topViewController(controller: presented)
		}
		return base
	}
	
	private class func _keyRootViewController() -> UIViewController? {
		let scenes = shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		let windows = scenes
			.filter { $0.activationState == .foregroundActive }
			.flatMap(\.windows)
		let key = windows.first(where: \.isKeyWindow)
			?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
			?? windows.first
			?? scenes.flatMap(\.windows).first
		return key?.rootViewController
	}
}
