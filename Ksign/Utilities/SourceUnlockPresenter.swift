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

		let storeURL = source.sourceURL ?? source.unlockURL
		SourceUnlockStore.setCode(code, for: storeURL)
		for alt in SourcesViewModel.shared.sources.keys {
			SourceUnlockStore.setCode(code, for: alt.sourceURL)
		}

		await SourcesViewModel.shared.fetchSources(
			Array(SourcesViewModel.shared.sources.keys),
			refresh: true
		)

		let unlocked = SourcesViewModel.shared.sources.values.contains { repo in
			repo.apps.contains { candidate in
				candidate.name == app.name && !candidate.needsUnlock && candidate.currentDownloadUrl != nil
			}
		}

		if unlocked {
			UINotificationFeedbackGenerator().notificationOccurred(.success)
			onUnlocked?()
		} else {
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
