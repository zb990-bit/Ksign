//
//  UDIDSafariView.swift
//  Ksign
//
//  隐藏 Safari 外观、保留描述文件下载：
//  - 正常 present SFSafariViewController（系统弹窗依赖它，不可提前 dismiss）
//  - 在 safari.view 上盖设置页截图，挡住灰网页
//  - 「允许下载」弹窗叠在 VC 上，仍可点
//  - 弹窗关闭后再收起 Safari，描述文件才会进系统设置
//

import UIKit
import SafariServices

enum UDIDProfilePresenter {
	private static var safari: SFSafariViewController?
	private static var coverView: UIView?
	private static var snapshotTemplate: UIView?
	private static var activeObserver: NSObjectProtocol?
	private static var resignObserver: NSObjectProtocol?
	private static var pollTimer: Timer?
	private static var sawResign = false
	private static var sawAlert = false

	@MainActor
	static func present(url: URL) {
		dismiss(animated: false)
		sawResign = false
		sawAlert = false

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

		let snap = sourceWindow.snapshotView(afterScreenUpdates: false) ?? {
			let v = UIView(frame: sourceWindow.bounds)
			v.backgroundColor = .systemBackground
			return v
		}()
		snapshotTemplate = snap

		let presenter = topViewController(from: root)
		let config = SFSafariViewController.Configuration()
		config.barCollapsingEnabled = false
		config.entersReaderIfAvailable = false
		let safari = SFSafariViewController(url: url, configuration: config)
		safari.delegate = PromptDelegate.shared
		safari.modalPresentationStyle = .overFullScreen
		safari.modalTransitionStyle = .crossDissolve
		self.safari = safari

		presenter.present(safari, animated: false) {
			installCover(on: safari)
			startPollingAlert(on: safari)
		}
		DispatchQueue.main.async {
			installCover(on: safari)
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
			Task { @MainActor in
				installCover(on: safari)
			}
		}

		resignObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.willResignActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			Task { @MainActor in sawResign = true }
		}
		activeObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.didBecomeActiveNotification,
			object: nil,
			queue: .main
		) { _ in
			Task { @MainActor in
				guard sawResign else { return }
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
					Task { @MainActor in
						dismiss(animated: false)
					}
				}
			}
		}
	}

	@MainActor
	private static func installCover(on safari: SFSafariViewController) {
		coverView?.removeFromSuperview()
		guard let template = snapshotTemplate,
			  let snap = template.snapshotView(afterScreenUpdates: false) ?? optionalCopy(template)
		else { return }

		let cover = UIView(frame: safari.view.bounds)
		cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		cover.backgroundColor = .systemBackground
		snap.frame = cover.bounds
		snap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
		cover.addSubview(snap)
		// 挡住网页点击；系统 UIAlertController 在更高层，不受影响
		cover.isUserInteractionEnabled = true
		safari.view.addSubview(cover)
		safari.view.bringSubviewToFront(cover)
		coverView = cover
	}

	private static func optionalCopy(_ view: UIView) -> UIView? {
		view.snapshotView(afterScreenUpdates: true)
	}

	/// 监测「允许/忽略」弹窗出现又消失 → 再 dismiss（此时描述文件已交给系统）
	@MainActor
	private static func startPollingAlert(on safari: SFSafariViewController) {
		pollTimer?.invalidate()
		pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
			Task { @MainActor in
				guard let safari = self.safari else {
					self.pollTimer?.invalidate()
					self.pollTimer = nil
					return
				}
				if safari.presentedViewController != nil {
					sawAlert = true
					// 弹窗期间确保盖层还在
					if coverView?.superview == nil {
						installCover(on: safari)
					}
				} else if sawAlert {
					// 弹窗已关：允许或忽略；稍等让下载提交给系统
					self.pollTimer?.invalidate()
					self.pollTimer = nil
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
						Task { @MainActor in
							dismiss(animated: false)
						}
					}
				}
			}
		}
	}

	@MainActor
	static func dismiss(animated: Bool) {
		pollTimer?.invalidate()
		pollTimer = nil
		if let resignObserver {
			NotificationCenter.default.removeObserver(resignObserver)
			self.resignObserver = nil
		}
		if let activeObserver {
			NotificationCenter.default.removeObserver(activeObserver)
			self.activeObserver = nil
		}
		coverView?.removeFromSuperview()
		coverView = nil
		snapshotTemplate = nil
		if let safari {
			self.safari = nil
			if safari.presentingViewController != nil {
				safari.dismiss(animated: animated)
			}
		}
		sawResign = false
		sawAlert = false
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

		func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
			Task { @MainActor in
				UDIDProfilePresenter.dismiss(animated: false)
			}
		}
	}
}
