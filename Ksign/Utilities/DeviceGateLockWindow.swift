//
//  DeviceGateLockWindow.swift
//  Ksign
//
//  独立 UIWindow 展示拉黑/到期公告，避免 SwiftUI 生命周期取消导致「看不见弹窗就退出」。
//

import SwiftUI
import UIKit

@MainActor
enum DeviceGateLockWindow {
	private static var window: UIWindow?
	private static var exitTask: Task<Void, Never>?
	private static var presentedToken: String?

	static func present(_ result: DeviceGateResult) {
		let token = [
			result.status.rawValue,
			result.title,
			result.message,
			String(result.exitAfter),
		].joined(separator: "|")
		if presentedToken == token, window != nil {
			return
		}
		presentedToken = token

		guard let scene = UIApplication.shared.connectedScenes
			.compactMap({ $0 as? UIWindowScene })
			.first(where: { $0.activationState == .foregroundActive })
			?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
		else {
			// Scene 尚未就绪：稍后再试，保证一定能弹出
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 200_000_000)
				present(result)
			}
			return
		}

		let host = UIHostingController(
			rootView: DeviceGateOverlay(result: result, ownsExit: false)
		)
		host.view.backgroundColor = .clear

		let win = UIWindow(windowScene: scene)
		win.windowLevel = UIWindow.Level.alert + 2
		win.rootViewController = host
		win.isHidden = false
		win.makeKeyAndVisible()
		window = win

		scheduleExit(for: result)
	}

	static func dismiss() {
		exitTask?.cancel()
		exitTask = nil
		presentedToken = nil
		window?.isHidden = true
		window = nil
	}

	private static func scheduleExit(for result: DeviceGateResult) {
		exitTask?.cancel()
		let seconds = displaySeconds(for: result)
		exitTask = Task { @MainActor in
			// 先给首帧绘制留时间
			try? await Task.sleep(nanoseconds: 400_000_000)
			if Task.isCancelled { return }
			try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
			if Task.isCancelled { return }
			exit(0)
		}
	}

	static func displaySeconds(for result: DeviceGateResult) -> Int {
		let floor = result.status == .blacklisted ? 8 : 10
		let raw = result.exitAfter > 0 ? result.exitAfter : floor
		return max(raw, floor)
	}
}
