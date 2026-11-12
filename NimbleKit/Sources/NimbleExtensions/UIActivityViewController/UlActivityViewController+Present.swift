//
//  UlActivityViewController+Present.swift
//  NimbleKit
//
//  Created by samara on 30.04.2025.
//

import UIKit.UIActivityViewController

extension UIActivityViewController {
	static public func show(
		_ presenter: UIViewController? = nil,
		activityItems: [Any],
		applicationActivities: [UIActivity]? = nil,
		completion: (() -> Void)? = nil
	) {
		guard let presenter = presenter ?? UIApplication.topViewController() else {
			completion?()
			return
		}
		
		let controller = Self(
			activityItems: activityItems,
			applicationActivities: applicationActivities
		)
		
		if let popover = controller.popoverPresentationController {
			popover.sourceView = presenter.view
			popover.sourceRect = CGRect(
				x: presenter.view.bounds.midX,
				y: presenter.view.bounds.midY,
				width: 0,
				height: 0
			)
			popover.permittedArrowDirections = []
		}
		
		if let completion {
			controller.completionWithItemsHandler = { _, _, _, _ in
				completion()
			}
		}
		
		presenter.present(controller, animated: true)
	}
}
