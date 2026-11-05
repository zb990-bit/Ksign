//
//  SourceUnlockPresenter.swift
//  Ksign
//
//  UIKit alert for source unlock — SwiftUI .alert inside UIHostingConfiguration
//  (UITableView cells) often fails to present.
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
				await submit(
					code: code,
					source: source,
					app: app,
					host: host,
					onUnlocked: onUnlocked
				)
			}
		})

		alert.addAction(UIAlertAction(title: .localized("Get Unlock Code"), style: .default) { _ in
			openPayURL(source: source, host: host)
		})

		alert.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))

		host.present(alert, animated: true)
	}

	private static func openPayURL(source: ASRepository, host: UIViewController) {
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
		host: UIViewController,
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

		// 仅用于输入框回填，不要拿去拼每次拉列表（code= 会破坏应用 JSON）
		SourceUnlockStore.setCode(code, for: source.sourceURL ?? source.unlockURL)

		do {
			let result = try await ASRepositoryFetcher.submitUnlockCode(
				to: endpoint,
				udid: BoundDeviceUDID.current,
				code: code
			)

			// 无论成功还是「已使用」，都用 UDID 再拉一次列表
			await SourcesViewModel.shared.fetchSources(
				Array(SourcesViewModel.shared.sources.keys),
				refresh: true
			)

			let hasDownload = SourcesViewModel.shared.sources.values.contains { repo in
				repo.apps.contains { $0.name == app.name && $0.currentDownloadUrl != nil }
					|| repo.apps.contains { $0.currentDownloadUrl != nil }
			}

			if result.ok || hasDownload {
				UINotificationFeedbackGenerator().notificationOccurred(.success)
				onUnlocked?()
				if !hasDownload {
					// 卡密接口成功但列表仍无地址：提示用户下拉刷新
					let tip = UIAlertController(
						title: .localized("Unlock Source"),
						message: result.message,
						preferredStyle: .alert
					)
					tip.addAction(UIAlertAction(title: .localized("Close"), style: .cancel))
					topViewController()?.present(tip, animated: true)
				}
				return
			}

			UINotificationFeedbackGenerator().notificationOccurred(.error)
			presentAgain(
				source: source,
				app: app,
				message: result.message.isEmpty
					? .localized("Unlock failed. Check the code or buy a new one.")
					: result.message,
				onUnlocked: onUnlocked
			)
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
				await submit(code: code, source: source, app: app, host: host, onUnlocked: onUnlocked)
			}
		})
		alert.addAction(UIAlertAction(title: .localized("Get Unlock Code"), style: .default) { _ in
			openPayURL(source: source, host: host)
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
