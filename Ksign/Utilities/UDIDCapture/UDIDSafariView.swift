//
//  UDIDSafariView.swift
//  Ksign
//
//  无感拉取描述文件：
//  - 透明 SFSafariViewController（无整页灰网页）
//  - 短时截图盖住加载闪动；系统弹窗出现后只揭盖，不立刻拆 Safari（避免弹窗被关掉）
//  - 用户点「允许/忽略」后（回前台）再收掉 Safari
//

import UIKit
import SafariServices

enum UDIDProfilePresenter {
	private static var safari: SFSafariViewController?
	private static var coverWindow: UIWindow?
	private static var resignObserver: NSObjectProtocol?
	private static var activeObserver: NSObjectProtocol?
	private static var sawResign = false
	private static var coverRemoved = false

	/// 在当前界面上无感打开 profile URL。
	@MainActor
	static func present(url: URL) {
		dismiss(animated: false)
		sawResign = false
		coverRemoved = false
		PromptDelegate.shared.reset()

		guard let scene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { $0.activationState == .foregroundActive })
			?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
			let sourceWindow = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
			let root = sourceWindow.rootViewController
		else {
			UIApplication.shared.open(url)
			return
		}

		let presenter = topViewController(from: root)

		// 短时截图：挡住 present 瞬间；窗口低于系统弹窗
		let snapshot = sourceWindow.snapshotView(afterScreenUpdates: false) ?? {
			let v = UIView(frame: sourceWindow.bounds)
			v.backgroundColor = .systemBackground
			return v
		}()
		snapshot.isUserInteractionEnabled = false

		let cover = UIWindow(windowScene: scene)
		cover.frame = sourceWindow.frame
		cover.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
		cover.backgroundColor = .clear
		let host = UIViewController()
		host.view.backgroundColor = .clear
		snapshot.frame = host.view.bounds
		snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		host.view.addSubview(snapshot)
		cover.rootViewController = host
		cover.makeKeyAndVisible()
		coverWindow = cover

		let config = SFSafariViewController.Configuration()
		config.barCollapsingEnabled = false
		config.entersReaderIfAvailable = false
		let safari = SFSafariViewController(url: url, configuration: config)
		safari.delegate = PromptDelegate.shared
		safari.modalPresentationStyle = .overFullScreen
		safari.view.alpha = 0.01
		safari.view.backgroundColor = .clear
		safari.modalTransitionStyle = .crossDissolve
		self.safari = safari

		PromptDelegate.shared.onLoad = {
			// 加载完成：揭盖，露出底下设置页；透明 Safari 继续托住系统弹窗
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
				Task { @MainActor in
					removeCoverOnly()
				}
			}
		}

		resignObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.willResignActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			Task { @MainActor in
				sawResign = true
				removeCoverOnly()
			}
		}

		activeObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			Task { @MainActor in
				// 用户已处理弹窗（允许/忽略）后回前台，再拆掉透明 Safari
				guard sawResign else { return }
				dismiss(animated: false)
			}
		}

		presenter.present(safari, animated: false)
		DispatchQueue.main.async {
			coverWindow?.makeKeyAndVisible()
		}
		// 加载慢时也揭盖，避免一直冻屏；Safari 仍保留
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
			Task { @MainActor in
				removeCoverOnly()
			}
		}
	}

	@MainActor
	private static func removeCoverOnly() {
		guard !coverRemoved else { return }
		coverRemoved = true
		coverWindow?.isHidden = true
		coverWindow?.rootViewController = nil
		coverWindow = nil
	}

	@MainActor
	static func dismiss(animated: Bool) {
		if let resignObserver {
			NotificationCenter.default.removeObserver(resignObserver)
			self.resignObserver = nil
		}
		if let activeObserver {
			NotificationCenter.default.removeObserver(activeObserver)
			self.activeObserver = nil
		}
		removeCoverOnly()
		if let safari {
			self.safari = nil
			if safari.presentingViewController != nil {
				safari.dismiss(animated: animated)
			}
		}
		PromptDelegate.shared.onLoad = nil
		sawResign = false
	}

	private static func topViewController(from root: UIViewController) -> UIViewController {
		var current = root
		while true {
			if let presented = current.presentedViewController {
				current = presented
				continue
			}
			if let nav = current as? UINavigationController, let visible = nav.visibleViewController {
				current = visible
				continue
			}
			if let tab = current as? UITabBarController, let selected = tab.selectedViewController {
				current = selected
				continue
			}
			break
		}
		return current
	}

	private final class PromptDelegate: NSObject, SFSafariViewControllerDelegate {
		static let shared = PromptDelegate()
		var onLoad: (() -> Void)?
		private var didFire = false

		func reset() {
			didFire = false
			onLoad = nil
		}

		func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
			Task { @MainActor in
				UDIDProfilePresenter.dismiss(animated: false)
			}
		}

		func safariViewController(_ controller: SFSafariViewController, didCompleteInitialLoad didLoadSuccessfully: Bool) {
			guard !didFire else { return }
			didFire = true
			let cb = onLoad
			onLoad = nil
			cb?()
		}
	}
}
