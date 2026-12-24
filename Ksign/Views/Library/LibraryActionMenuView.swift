//
//  LibraryActionMenuView.swift
//  Ksign
//
//  资料库弹窗：左图标右文字，分组用横线隔开。
//  高度不够时卡片内部滚动。
//

import SwiftUI
import UIKit

struct LibraryActionMenuView: View {
	let app: AppInfoPresentable
	var onSignAndInstall: () -> Void
	var onSign: () -> Void
	var onInstall: () -> Void
	var onOpen: () -> Void
	var onExport: () -> Void
	var onShowDylibs: () -> Void
	var onGetInfo: () -> Void
	var onDelete: () -> Void
	var onDismiss: () -> Void

	var body: some View {
		ZStack {
			Color.black.opacity(0.12)
				.ignoresSafeArea()
				.onTapGesture(perform: onDismiss)

			ViewThatFits(in: .vertical) {
				_card
				ScrollView {
					_card
				}
			}
			.padding(.horizontal, 48)
			.padding(.vertical, 16)
			.frame(maxWidth: 280)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
		}
	}

	private var _card: some View {
		VStack(spacing: 0) {
			ForEach(Array(_groups.enumerated()), id: \.offset) { index, group in
				if index > 0 {
					Divider()
						.padding(.horizontal, 16)
				}
				ForEach(Array(group.enumerated()), id: \.offset) { _, row in
					_item(row.title, systemImage: row.systemImage, destructive: row.destructive, action: row.action)
				}
			}
		}
		.padding(.vertical, 6)
		.frame(maxWidth: .infinity, alignment: .leading)
		.background(Color(uiColor: .systemBackground))
		.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
		.shadow(color: Color.black.opacity(0.14), radius: 18, y: 8)
	}

	private var _groups: [[_Row]] {
		var actions: [_Row] = []
		if app.isSigned {
			actions.append(_Row(.localized("Install"), "square.and.arrow.down", onInstall))
			if app.identifier != nil {
				actions.append(_Row(.localized("Open"), "app.badge.checkmark", onOpen))
			}
			actions.append(_Row(.localized("Re-sign"), "signature", onSign))
		} else {
			actions.append(_Row(.localized("Sign & Install"), "square.and.arrow.down", onSignAndInstall))
			actions.append(_Row(.localized("Sign"), "signature", onSign))
		}

		let extras = [
			_Row(.localized("Export"), "square.and.arrow.up", onExport),
			_Row(.localized("Show Dylibs"), "shippingbox", onShowDylibs),
			_Row(.localized("Get Info"), "info.circle", onGetInfo)
		]
		let destructive = [
			_Row(.localized("Delete"), "trash", onDelete, destructive: true)
		]
		return [actions, extras, destructive]
	}

	private func _item(
		_ title: String,
		systemImage: String,
		destructive: Bool = false,
		action: @escaping () -> Void
	) -> some View {
		Button(action: action) {
			HStack(spacing: 12) {
				Image(systemName: systemImage)
					.font(.body)
					.frame(width: 22, alignment: .center)
				Text(title)
					.font(.body)
				Spacer(minLength: 0)
			}
			.foregroundColor(destructive ? .red : .primary)
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
			.frame(maxWidth: .infinity, alignment: .leading)
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}

private struct _Row {
	let title: String
	let systemImage: String
	let action: () -> Void
	var destructive: Bool = false

	init(_ title: String, _ systemImage: String, _ action: @escaping () -> Void, destructive: Bool = false) {
		self.title = title
		self.systemImage = systemImage
		self.action = action
		self.destructive = destructive
	}
}
