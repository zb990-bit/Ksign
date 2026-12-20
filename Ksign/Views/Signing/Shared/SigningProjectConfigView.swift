//
//  SigningProjectConfigView.swift
//  Feather
//

import SwiftUI
import NimbleViews

/// 签名页「应用配置」：快捷开关仍写入同一份临时 Options。
struct SigningProjectConfigView: View {
	@Environment(\.dismiss) private var dismiss

	@Binding var options: Options
	var app: AppInfoPresentable
	var defaultOptions: Options
	/// 仅当签名选项里已配置默认 Key-Value 时显示入口。
	var showsKeyValue: Bool

	@State private var _contentHeight: CGFloat = 420
	@State private var _expanded = false
	@State private var _showMoreSettings = false
	@State private var _selectedDetent: PresentationDetent = .height(492)

	private var _sheetHeight: CGFloat {
		min(max(_contentHeight + 72, 320), 640)
	}

	private var _collapsedDetent: PresentationDetent {
		.height(_sheetHeight)
	}

	private func _setExpanded(_ expanded: Bool) {
		withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
			_expanded = expanded
			_selectedDetent = expanded ? .large : _collapsedDetent
		}
	}

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(alignment: .leading, spacing: 14) {
					LazyVGrid(
						columns: [
							GridItem(.flexible(), spacing: 8),
							GridItem(.flexible(), spacing: 8)
						],
						spacing: 8
					) {
						_chip(
							title: .localized("File Sharing"),
							systemImage: "folder.badge.person.crop",
							isOn: $options.fileSharing
						)
						_chip(
							title: .localized("Remove Provisioning"),
							systemImage: "doc.badge.gearshape",
							isOn: $options.removeProvisioning
						)
						_chip(
							title: .localized("GameMode"),
							systemImage: "gamecontroller",
							isOn: $options.gameMode
						)
						_chip(
							title: .localized("iPad Fullscreen"),
							systemImage: "ipad.landscape",
							isOn: $options.ipadFullscreen
						)
						_chip(
							title: .localized("Remove URL Scheme"),
							systemImage: "ellipsis.curlybraces",
							isOn: $options.removeURLScheme
						)
						_chip(
							title: .localized("Remove Watch Placeholder"),
							shortTitle: "移除 Watch",
							systemImage: "applewatch.slash",
							isOn: $options.removeWatchPlaceholder
						)
						_chip(
							title: .localized("Fix White Icon"),
							systemImage: "app",
							isOn: $options.isFixWhiteIconOn
						)
						_chip(
							title: .localized("Fix Dark Icon"),
							systemImage: "moon",
							isOn: $options.isFixDarkIconOn
						)
					}

					VStack(spacing: 0) {
						if showsKeyValue {
							SigningInfoPlistChangesView(
								changes: $options.infoPlistChangesDict,
								onEditorVisibility: { _setExpanded($0) }
							)
								.padding(.horizontal, 14)
								.padding(.vertical, 12)

							Divider()
								.padding(.leading, 14)
						}

						Button {
							_setExpanded(true)
							_showMoreSettings = true
						} label: {
							HStack(spacing: 10) {
								Image(systemName: "slider.horizontal.3")
									.font(.body.weight(.medium))
									.foregroundStyle(Color.accentColor)
									.frame(width: 22)
								Text(.localized("More Settings"))
									.foregroundStyle(.primary)
								Spacer(minLength: 0)
								Image(systemName: "chevron.right")
									.font(.caption.weight(.semibold))
									.foregroundStyle(.tertiary)
							}
							.padding(.horizontal, 14)
							.padding(.vertical, 14)
							.contentShape(Rectangle())
						}
						.buttonStyle(.plain)
					}
					.background(
						Color(.secondarySystemGroupedBackground),
						in: RoundedRectangle(cornerRadius: 16, style: .continuous)
					)
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 12)
				.background(
					GeometryReader { proxy in
						Color.clear.preference(key: SigningConfigHeightKey.self, value: proxy.size.height)
					}
				)
			}
			.onPreferenceChange(SigningConfigHeightKey.self) { height in
				guard height > 0 else { return }
				_contentHeight = height
				if !_expanded {
					_selectedDetent = _collapsedDetent
				}
			}
			.navigationDestination(isPresented: $_showMoreSettings) {
				Form {
					SigningOptionsView(
						options: $options,
						temporaryOptions: defaultOptions,
						app: app
					)
				}
				.navigationTitle(.localized("More Settings"))
			}
			.onChange(of: _showMoreSettings) { showing in
				if !showing {
					_setExpanded(false)
				}
			}
			.background(Color(.systemGroupedBackground))
			.navigationTitle("应用配置")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button("完成") {
						dismiss()
					}
				}
			}
		}
		.presentationDetents([_collapsedDetent, .large], selection: $_selectedDetent)
		.presentationDragIndicator(.visible)
	}

	private func _chip(
		title: String,
		shortTitle: String? = nil,
		systemImage: String,
		isOn: Binding<Bool>
	) -> some View {
		Button {
			isOn.wrappedValue.toggle()
		} label: {
			HStack(spacing: 6) {
				Image(systemName: systemImage)
					.font(.footnote.weight(.semibold))
				Text(shortTitle ?? title)
					.font(.subheadline.weight(.semibold))
					.lineLimit(1)
					.minimumScaleFactor(0.8)
				if isOn.wrappedValue {
					Image(systemName: "checkmark")
						.font(.caption.weight(.bold))
				}
			}
			.foregroundStyle(isOn.wrappedValue ? Color.white : Color.primary)
			.frame(maxWidth: .infinity)
			.padding(.horizontal, 8)
			.padding(.vertical, 12)
			.background(
				isOn.wrappedValue ? Color.accentColor : Color(.secondarySystemFill),
				in: RoundedRectangle(cornerRadius: 12, style: .continuous)
			)
		}
		.buttonStyle(.plain)
		.accessibilityLabel(title)
		.accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
	}
}

private struct SigningConfigHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 0
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}
