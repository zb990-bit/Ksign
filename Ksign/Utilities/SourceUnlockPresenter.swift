//
//  SourceUnlockPresenter.swift
//  Ksign
//
//  解锁闭环（对齐 ios.kyzspage.cn App.php / 后台卡密）：
//  1) 必须有本机绑定 UDID
//  2) 仅向 unlockURL/sourceURL 提交一次 code=（后台校验 fa_kami）
//  3) 「成功」→ 再用 UDID 拉列表；有 downloadURL 才算解锁完成
//  4) 「已使用」→ 不直接成功；用 UDID 拉列表，仅当本机已有有效卡密（有下载地址）才通过
//  5) 「不存在」等 → 直接失败，乱输无法解锁
//  6) 日常刷新只带 UDID，永不带 code=（否则会打到卡密分支）
//

import UIKit
import AltSourceKit

@MainActor
enum SourceUnlockPresenter {
	static func present(
		source: ASRepository,
		app: ASRepository.App,
		onUnlocked: (@MainActor () -> Void)? = nil
	) {
		guard let host = topViewController() else { return }

		if BoundDeviceUDID.current == nil {
			let tip = UIAlertController(
				title: .localized("Unlock Source"),
				message: .localized("Bind device UDID in Settings before unlocking."),
				preferredStyle: .alert
			)
			tip.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))
			host.present(tip, animated: true)
			return
		}

		let alert = UIAlertController(
			title: .localized("Unlock Source"),
			message: .localized("Unlock is unrelated to ESign. Verify the source is legitimate and do not add illegal sources."),
			preferredStyle: .alert
		)

		alert.addTextField { field in
			field.placeholder = .localized("Enter unlock code")
			field.autocapitalizationType = .none
			field.autocorrectionType = .no
			field.clearButtonMode = .whileEditing
			field.text = SourceUnlockStore.code(for: source.sourceURL ?? source.unlockURL)
		}

		alert.addAction(UIAlertAction(title: .localized("Unlock"), style: .default) { _ in
			let code = alert.textFields?.first?.text?
				.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			Task { @MainActor in
				await submit(code: code, source: source, app: app, onUnlocked: onUnlocked)
			}
		})

		alert.addAction(UIAlertAction(title: .localized("Get Unlock Code"), style: .default) { _ in
			openPayURL(source: source)
		})

		alert.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))
		host.present(alert, animated: true)
	}

	private static func openPayURL(source: ASRepository) {
		guard let host = topViewController() else { return }
		guard let url = source.currentPayURL else {
			let tip = UIAlertController(
				title: .localized("Unlock Source"),
				message: .localized("Purchase link is not configured in the source."),
				preferredStyle: .alert
			)
			tip.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))
			host.present(tip, animated: true)
			return
		}
		UIApplication.open(url)
	}

	private static func submit(
		code: String,
		source: ASRepository,
		app: ASRepository.App,
		onUnlocked: (@MainActor () -> Void)?
	) async {
		guard !code.isEmpty else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			presentAgain(
				source: source,
				app: app,
				message: .localized("Please enter an unlock code"),
				onUnlocked: onUnlocked
			)
			return
		}

		guard let udid = BoundDeviceUDID.current else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			presentAgain(
				source: source,
				app: app,
				message: .localized("Bind device UDID in Settings before unlocking."),
				onUnlocked: onUnlocked
			)
			return
		}

		guard let endpoint = source.unlockURL ?? source.sourceURL else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			presentAgain(
				source: source,
				app: app,
				message: .localized("Unlock failed. Check the code or buy a new one."),
				onUnlocked: onUnlocked
			)
			return
		}

		// 只缓存到输入框回填；列表刷新绝不附带 code=
		SourceUnlockStore.setCode(code, for: source.sourceURL ?? source.unlockURL)

		do {
			let result = try await ASRepositoryFetcher.submitUnlockCode(
				to: endpoint,
				udid: udid,
				code: code
			)

			switch result.outcome {
			case .rejected(let message):
				UINotificationFeedbackGenerator().notificationOccurred(.error)
				presentAgain(source: source, app: app, message: message, onUnlocked: onUnlocked)
				return

			case .activated, .alreadyUsed:
				// 卡密接口成功或「已使用」后，一律只带 UDID 拉列表做最终校验
				await SourcesViewModel.shared.fetchSources(
					Array(SourcesViewModel.shared.sources.keys),
					refresh: true
				)
				let unlocked = sourceHasDownloadableApps()
				if case .activated = result.outcome, unlocked {
					UINotificationFeedbackGenerator().notificationOccurred(.success)
					onUnlocked?()
					return
				}
				if case .alreadyUsed = result.outcome, unlocked {
					// 卡密已绑在本机且未到期 → 列表已有下载地址，允许通过
					UINotificationFeedbackGenerator().notificationOccurred(.success)
					onUnlocked?()
					return
				}
				// 已使用但本机拉不到下载地址 = 绑在别的设备 / 已过期
				UINotificationFeedbackGenerator().notificationOccurred(.error)
				let failMsg: String = {
					if case .alreadyUsed(let m) = result.outcome { return m }
					if case .activated(let m) = result.outcome {
						return m.isEmpty
							? .localized("Unlock failed. Check the code or buy a new one.")
							: m
					}
					return .localized("Unlock failed. Check the code or buy a new one.")
				}()
				presentAgain(source: source, app: app, message: failMsg, onUnlocked: onUnlocked)
			}
		} catch {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			presentAgain(
				source: source,
				app: app,
				message: .localized("Unlock failed. Check the code or buy a new one."),
				onUnlocked: onUnlocked
			)
		}
	}

	/// 后台放行的标志：应用带有真实 downloadURL
	private static func sourceHasDownloadableApps() -> Bool {
		SourcesViewModel.shared.sources.values.contains { repo in
			repo.apps.contains { $0.currentDownloadUrl != nil }
		}
	}

	private static func presentAgain(
		source: ASRepository,
		app: ASRepository.App,
		message: String,
		onUnlocked: (@MainActor () -> Void)?
	) {
		guard let host = topViewController() else { return }
		let alert = UIAlertController(
			title: .localized("Unlock Source"),
			message: message,
			preferredStyle: .alert
		)
		alert.addTextField { field in
			field.placeholder = .localized("Enter unlock code")
			field.autocapitalizationType = .none
			field.autocorrectionType = .no
			field.text = SourceUnlockStore.code(for: source.sourceURL ?? source.unlockURL)
		}
		alert.addAction(UIAlertAction(title: .localized("Unlock"), style: .default) { _ in
			let code = alert.textFields?.first?.text?
				.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			Task { @MainActor in
				await submit(code: code, source: source, app: app, onUnlocked: onUnlocked)
			}
		})
		alert.addAction(UIAlertAction(title: .localized("Get Unlock Code"), style: .default) { _ in
			openPayURL(source: source)
		})
		alert.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))
		host.present(alert, animated: true)
	}

	private static func topViewController(
		base: UIViewController? = UIApplication.shared.connectedScenes
			.compactMap { ($0 as? UIWindowScene)?.keyWindow }
			.first?
			.rootViewController
	) -> UIViewController? {
		if let nav = base as? UINavigationController {
			return topViewController(base: nav.visibleViewController)
		}
		if let tab = base as? UITabBarController {
			return topViewController(base: tab.selectedViewController)
		}
		if let presented = base?.presentedViewController {
			return topViewController(base: presented)
		}
		return base
	}
}
