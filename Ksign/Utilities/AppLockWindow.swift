//
//  AppLockWindow.swift
//  Ksign
//
//  独立 UIWindow 展示到期、拉黑、安全拦截提示。
//  窗口真正显示之后才开始倒计时，避免还没看到提示就退出。
//

import SwiftUI
import UIKit

@MainActor
enum AppLockWindow {
	private static var window: UIWindow?
	private static var exitTask: Task<Void, Never>?
	private static var retryTask: Task<Void, Never>?
	private static var current: AppLockNotice?
	private static var visible = false

	static func present(_ notice: AppLockNotice) {
		if !Thread.isMainThread {
			Task { @MainActor in present(notice) }
			return
		}

		// 拉黑、到期提示优先保留，避免被随后的安全上报盖掉或直接退出。
		if let current, current.kind != .security, notice.kind == .security {
			return
		}

		if current == notice, window != nil, visible {
			return
		}

		current = notice
		show(notice)
	}

	static func dismissGate() {
		guard current?.kind != .security else { return }
		dismiss()
	}

	static func dismiss() {
		exitTask?.cancel()
		exitTask = nil
		retryTask?.cancel()
		retryTask = nil
		current = nil
		visible = false
		window?.isHidden = true
		window = nil
	}

	private static func show(_ notice: AppLockNotice) {
		guard let scene = activeScene() else {
			retryTask?.cancel()
			retryTask = Task { @MainActor in
				try? await Task.sleep(nanoseconds: 200_000_000)
				guard !Task.isCancelled, current == notice else { return }
				show(notice)
			}
			return
		}

		let host = UIHostingController(rootView: AppLockOverlay(notice: notice))
		host.view.backgroundColor = .black

		let win = UIWindow(windowScene: scene)
		win.windowLevel = UIWindow.Level.alert + 2
		win.backgroundColor = .black
		win.rootViewController = host
		win.isHidden = false
		win.makeKeyAndVisible()
		let previous = window
		window = win
		previous?.isHidden = true
		visible = true
		scheduleExit(for: notice)
	}

	private static func activeScene() -> UIWindowScene? {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		return scenes.first(where: { $0.activationState == .foregroundActive })
			?? scenes.first(where: { $0.activationState == .foregroundInactive })
			?? scenes.first
	}

	private static func scheduleExit(for notice: AppLockNotice) {
		exitTask?.cancel()
		let seconds = notice.displaySeconds
		exitTask = Task { @MainActor in
			// 先确认窗口已经露出来，再开始倒计时。
			try? await Task.sleep(nanoseconds: 400_000_000)
			if Task.isCancelled { return }
			guard visible, current == notice else { return }
			try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
			if Task.isCancelled { return }
			guard current == notice else { return }
			exit(0)
		}
	}
}
