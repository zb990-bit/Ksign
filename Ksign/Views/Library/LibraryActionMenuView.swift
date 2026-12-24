//
//  LibraryActionMenuView.swift
//  Ksign
//
//  资料库弹窗：左图标右文字，分组用横线隔开。
//  菜单贴在被点中的应用旁边，这一行保持可见。
//

import SwiftUI
import UIKit

struct LibraryActionMenuView: View {
	let app: AppInfoPresentable
	var anchor: CGRect
	var onSignAndInstall: () -> Void
	var onSign: () -> Void
	var onInstall: () -> Void
	var onOpen: () -> Void
	var onExport: () -> Void
	var onShowDylibs: () -> Void
	var onGetInfo: () -> Void
	var onDelete: () -> Void
	var onDismiss: () -> Void

	@State private var _cardHeight: CGFloat = 0

	var body: some View {
		GeometryReader { geo in
			let container = geo.frame(in: .global)
			let localAnchor = _localAnchor(in: container, size: geo.size)
			let layout = _layout(anchor: localAnchor, container: geo.size, safeArea: geo.safeAreaInsets)

			ZStack(alignment: .topLeading) {
				_dim(cutout: localAnchor, in: geo.size)
					.onTapGesture(perform: onDismiss)

				_menu(maxHeight: layout.maxHeight)
					.frame(width: layout.width)
					.opacity(_cardHeight > 1 ? 1 : 0)
					.offset(x: layout.x, y: layout.y)
			}
		}
		.ignoresSafeArea()
	}

	private func _dim(cutout: CGRect, in size: CGSize) -> some View {
		Color.black.opacity(0.18)
			.frame(width: size.width, height: size.height)
			.overlay(
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.frame(width: max(cutout.width - 8, 0), height: max(cutout.height - 4, 0))
					.position(x: cutout.midX, y: cutout.midY)
					.blendMode(.destinationOut)
			)
			.compositingGroup()
	}

	private func _menu(maxHeight: CGFloat) -> some View {
		let visibleHeight = _cardHeight > 1 ? min(_cardHeight, max(maxHeight, 120)) : nil
		return ScrollView {
			_card
				.background(
					GeometryReader { cardGeo in
						Color.clear
							.onAppear { _cardHeight = cardGeo.size.height }
							.onChange(of: cardGeo.size.height) { _cardHeight = $0 }
					}
				)
		}
		.frame(height: visibleHeight)
		.scrollDisabled(_cardHeight <= maxHeight + 1)
	}

	private func _localAnchor(in container: CGRect, size: CGSize) -> CGRect {
		guard anchor.width > 1, anchor.height > 1 else {
			return CGRect(x: 16, y: size.height * 0.28, width: size.width - 32, height: 56)
		}
		return anchor.offsetBy(dx: -container.minX, dy: -container.minY)
	}

	private func _layout(anchor: CGRect, container: CGSize, safeArea: EdgeInsets) -> (x: CGFloat, y: CGFloat, width: CGFloat, maxHeight: CGFloat) {
		let margin: CGFloat = 16
		let gap: CGFloat = 8
		let width = min(280, container.width - margin * 2)
		let minX = margin
		let maxX = container.width - margin - width
		let x = min(max(anchor.minX + 12, minX), max(maxX, minX))

		let topLimit = safeArea.top + 8
		let bottomLimit = container.height - safeArea.bottom - 8
		let menuHeight = _cardHeight > 1 ? _cardHeight : 320
		let spaceBelow = bottomLimit - (anchor.maxY + gap)
		let spaceAbove = (anchor.minY - gap) - topLimit

		let y: CGFloat
		let maxHeight: CGFloat
		if spaceBelow >= menuHeight {
			y = anchor.maxY + gap
			maxHeight = spaceBelow
		} else if spaceAbove >= menuHeight {
			y = anchor.minY - gap - menuHeight
			maxHeight = spaceAbove
		} else if spaceBelow >= spaceAbove {
			maxHeight = max(spaceBelow, 120)
			y = anchor.maxY + gap
		} else {
			maxHeight = max(spaceAbove, 120)
			y = max(topLimit, anchor.minY - gap - maxHeight)
		}
		return (x, y, width, maxHeight)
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
		.modifier(LibraryMenuGlassBackground())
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

private struct LibraryMenuGlassBackground: ViewModifier {
	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content
				.background(.thickMaterial)
				.glassEffect(.regular, in: .rect(cornerRadius: 22))
				.shadow(color: Color.black.opacity(0.12), radius: 18, y: 8)
		} else {
			content
				.background(.thickMaterial)
				.clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
				.overlay(
					RoundedRectangle(cornerRadius: 22, style: .continuous)
						.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
				)
				.shadow(color: Color.black.opacity(0.12), radius: 18, y: 8)
		}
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
