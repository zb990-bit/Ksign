//
//  UIApplication+open.swift
//  Feather
//
//  Created by samara on 21.04.2025.
//

import UIKit.UIApplication
import ObjectiveC.runtime

extension UIApplication {
	/// Opens an `itms-services://` (or other sensitive) URL via LSApplicationWorkspace
	/// without bouncing through Safari.
	/// - Parameter url: URL to open
	/// - Returns: Whether the private open call was successfully dispatched
	@discardableResult
	static public func openSensitiveURL(_ url: URL) -> Bool {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ==" // defaultWorkspace
		let openSelectorBase64 = "b3BlblNlbnNpdGl2ZVVSTDp3aXRoT3B0aW9uczo=" // openSensitiveURL:withOptions:

		guard
			let className = String(data: Data(base64Encoded: classNameBase64)!, encoding: .utf8),
			let defaultSelector = String(data: Data(base64Encoded: defaultSelectorBase64)!, encoding: .utf8),
			let openSelector = String(data: Data(base64Encoded: openSelectorBase64)!, encoding: .utf8),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue()
		else {
			shared.open(url, options: [:])
			return false
		}

		_ = workspace.perform(NSSelectorFromString(openSelector), with: url, with: nil)
		return true
	}

	/// Opens an app with an identifier
	/// - Parameter identifier: Application identifier
	static public func openApp(with identifier: String) {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" 			// LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ=="     			// defaultWorkspace
		let openSelectorBase64 = "b3BlbkFwcGxpY2F0aW9uV2l0aEJ1bmRsZUlEOg==" // openApplicationWithBundleID:
		
		guard
			let classNameData = Data(base64Encoded: classNameBase64),
			let defaultSelectorData = Data(base64Encoded: defaultSelectorBase64),
			let openSelectorData = Data(base64Encoded: openSelectorBase64),
			let className = String(data: classNameData, encoding: .utf8),
			let defaultSelector = String(data: defaultSelectorData, encoding: .utf8),
			let openSelector = String(data: openSelectorData, encoding: .utf8)
		else {
			return
		}
		
		guard
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue()
		else {
			return
		}
		
		_ = workspace.perform(NSSelectorFromString(openSelector), with: identifier)
	}
    
    
	/// Returns install progress for a bundle identifier (0.0 – 1.0)
	/// - Parameters:
	///   - identifier: Bundle identifier
	///   - synchronous: Whether the call should block
	/// - Returns: Progress value if available
	static public func installProgress(
		for identifier: String,
		makeSynchronous synchronous: Bool = true
	) -> Double? {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ==" // defaultWorkspace
		// installProgressForBundleID:makeSynchronous:
		let progressSelectorBase64 = "aW5zdGFsbFByb2dyZXNzRm9yQnVuZGxlSUQ6bWFrZVN5bmNocm9ub3VzOg=="

		guard
			let className = String(data: Data(base64Encoded: classNameBase64)!, encoding: .utf8),
			let defaultSelector = String(data: Data(base64Encoded: defaultSelectorBase64)!, encoding: .utf8),
			let progressSelectorName = String(data: Data(base64Encoded: progressSelectorBase64)!, encoding: .utf8),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?.takeUnretainedValue()
		else { return nil }

		let selector = NSSelectorFromString(progressSelectorName)
		guard let method = class_getInstanceMethod(object_getClass(workspace), selector) else {
			return nil
		}

		// perform(_:with:with:) cannot pass a real BOOL; use the IMP directly.
		typealias InstallProgressIMP = @convention(c) (
			AnyObject,
			Selector,
			NSString,
			Bool
		) -> AnyObject?

		let imp = unsafeBitCast(
			method_getImplementation(method),
			to: InstallProgressIMP.self
		)
		guard let result = imp(
			workspace as AnyObject,
			selector,
			identifier as NSString,
			synchronous
		) else {
			return nil
		}

		if let progress = result as? Progress {
			return progress.fractionCompleted
		}
		return nil
	}

	/// Whether an app with the given bundle ID is currently installed.
	static public func isAppInstalled(bundleID: String) -> Bool {
		let classNameBase64 = "TFNBcHBsaWNhdGlvbldvcmtzcGFjZQ==" // LSApplicationWorkspace
		let defaultSelectorBase64 = "ZGVmYXVsdFdvcmtzcGFjZQ==" // defaultWorkspace
		// applicationIsInstalled:
		let installedSelectorBase64 = "YXBwbGljYXRpb25Jc0luc3RhbGxlZDo="

		guard
			let className = String(data: Data(base64Encoded: classNameBase64)!, encoding: .utf8),
			let defaultSelector = String(data: Data(base64Encoded: defaultSelectorBase64)!, encoding: .utf8),
			let installedSelectorName = String(
				data: Data(base64Encoded: installedSelectorBase64)!,
				encoding: .utf8
			),
			let workspaceClass = NSClassFromString(className) as? NSObject.Type,
			let workspace = workspaceClass.perform(NSSelectorFromString(defaultSelector))?
				.takeUnretainedValue()
		else {
			return false
		}

		let selector = NSSelectorFromString(installedSelectorName)
		guard let method = class_getInstanceMethod(object_getClass(workspace), selector) else {
			return false
		}

		typealias IsInstalledIMP = @convention(c) (AnyObject, Selector, NSString) -> Bool
		let imp = unsafeBitCast(method_getImplementation(method), to: IsInstalledIMP.self)
		return imp(workspace as AnyObject, selector, bundleID as NSString)
	}
}
