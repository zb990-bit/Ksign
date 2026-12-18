//
//  SourcesAddView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import AltSourceKit

// MARK: - View
struct SourcesAddView: View {
	@Environment(\.dismiss) var dismiss

	@State private var _isImporting = false
	@State private var _sourceURL = ""

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Source"), displayMode: .inline) {
			Form {
				Section {
					TextField(.localized("Source Repo URL"), text: $_sourceURL)
						.keyboardType(.URL)
				} footer: {
					Text(.localized("Enter a URL to start validation."))
				}

				Section {
					Button(.localized("Import"), systemImage: "square.and.arrow.down") {
						_isImporting = true
						_addCode(UIPasteboard.general.string) {
							UINotificationFeedbackGenerator().notificationOccurred(.success)
							dismiss()
						}
					}

					Button(.localized("Export"), systemImage: "doc.on.clipboard") {
						UIPasteboard.general.string = Storage.shared.getSources().map {
							$0.sourceURL!.absoluteString
						}.joined(separator: "\n")
						UINotificationFeedbackGenerator().notificationOccurred(.success)
						UIAlertController.showAlertWithOk(
							title: .localized("Success"),
							message: .localized("All sources copied to clipboard.")
						)
					}
				} footer: {
					Text(.localized("Supports importing from KravaSign/MapleSign and ESign. Encrypted appstore / appstore_v1 sources are supported."))
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)

				if !_isImporting {
					NBToolbarButton(
						.localized("Save"),
						style: .text,
						placement: .confirmationAction,
						isDisabled: _sourceURL.isEmpty
					) {
						_isImporting = true
						FR.handleSource(_sourceURL) {
							_isImporting = false
							dismiss()
						}
					}
				} else {
					ToolbarItem(placement: .confirmationAction) {
						ProgressView()
					}
				}
			}
		}
	}

	private func _addCode(
		_ code: String?,
		competion: @escaping () -> Void
	) {
		guard let code else {
			_isImporting = false
			return
		}

		let handler = ASDeobfuscator(with: code)
		let repoUrls = handler.decode().compactMap { URL(string: $0) }
		guard !repoUrls.isEmpty else {
			_isImporting = false
			return
		}

		Task.detached(priority: .userInitiated) {
			let repositories = await withTaskGroup(
				of: (URL, ASRepository)?.self,
				returning: [URL: ASRepository].self
			) { group in
				for url in repoUrls {
					group.addTask {
						do {
							let repo = try await ASRepositoryFetcher.fetch(from: url)
							return (url, repo)
						} catch {
							print("Failed to fetch \(url): \(error)")
							return nil
						}
					}
				}

				var collected: [URL: ASRepository] = [:]
				for await item in group {
					if let item {
						collected[item.0] = item.1
					}
				}
				return collected
			}

			await MainActor.run {
				_isImporting = false
				guard !repositories.isEmpty else { return }
				Storage.shared.addSources(repos: repositories) { _ in
					for (url, repo) in repositories {
						ServerSourceLedger.markUserOwned(url.absoluteString)
						SourcesViewModel.shared.applyPreloaded(repo, for: url)
					}
					Task {
						await SourcesViewModel.shared.fetchSources(
							Storage.shared.getSources(),
							refresh: true
						)
					}
					competion()
				}
			}
		}
	}
}
