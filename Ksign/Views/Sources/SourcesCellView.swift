//
//  SourcesCellView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import NukeUI
import AltSourceKit

// MARK: - View
struct SourcesCellView: View {
	var source: AltSource
	@ObservedObject private var viewModel = SourcesViewModel.shared

	/// 优先用源 JSON 里当前配置的图标；Core Data 里旧 iconURL 仅作兜底（避免一直固定首次添加时的图）
	/// 保留 http（已开 ATS），勿强转 https，部分源 CDN 仅 http 可用。
	private var resolvedIconURL: URL? {
		viewModel.repository(for: source)?.currentIconURL ?? source.iconURL
	}

	// MARK: Body
	var body: some View {
		FRIconCellView(
			title: source.name ?? .localized("Unknown"),
			subtitle: source.sourceURL?.absoluteString ?? "",
			iconUrl: resolvedIconURL
		)
		.swipeActions {
			_actions(for: source)
			_contextActions(for: source)
		}
		.contextMenu {
			_contextActions(for: source)
			Divider()
			_actions(for: source)
		}
	}
}

// MARK: - Extension: View
extension SourcesCellView {
	@ViewBuilder
	private func _actions(for source: AltSource) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			Storage.shared.deleteSource(for: source)
		}
	}
	
	@ViewBuilder
	private func _contextActions(for source: AltSource) -> some View {
		Button(.localized("Copy"), systemImage: "doc.on.clipboard") {
			UIPasteboard.general.string = source.sourceURL?.absoluteString
		}
	}
}
