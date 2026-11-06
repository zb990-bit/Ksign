//
//  SourceAppsFilterSheet.swift
//  Ksign
//
//  应用商店底部「筛选」弹窗：分类 / 付费 / 排序
//

import SwiftUI
import NimbleViews

enum SourceAppsPaymentFilter: String, CaseIterable, Identifiable {
	case all
	case free
	case paid
	
	var id: String { rawValue }
	
	var title: String {
		switch self {
		case .all: return .localized("All")
		case .free: return .localized("Free")
		case .paid: return .localized("Paid")
		}
	}
}

private struct FilterSheetContentHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 0
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = max(value, nextValue())
	}
}

struct SourceAppsFilterSheet: View {
	@Environment(\.dismiss) private var dismiss
	
	let categories: [String]
	@Binding var selectedCategory: String?
	@Binding var paymentFilter: SourceAppsPaymentFilter
	@Binding var sortOption: SourceAppsView.SortOption
	@Binding var sortAscending: Bool
	
	/// 导航栏 + 拖拽条大致高度；内容区实测后相加作为 detent。
	@State private var _sheetHeight: CGFloat = 320
	private let _chromeHeight: CGFloat = 56
	
	var body: some View {
		NavigationStack {
			VStack(alignment: .leading, spacing: 22) {
				_section(title: .localized("Category")) {
					_chipRow(items: [_allLabel] + categories, selected: selectedCategoryTitle) { title in
						if title == _allLabel {
							selectedCategory = nil
						} else {
							selectedCategory = title
						}
					}
				}
				
				_section(title: .localized("Payment")) {
					_chipRow(
						items: SourceAppsPaymentFilter.allCases.map(\.title),
						selected: paymentFilter.title
					) { title in
						if let match = SourceAppsPaymentFilter.allCases.first(where: { $0.title == title }) {
							paymentFilter = match
						}
					}
				}
				
				_section(title: .localized("Sort")) {
					_chipRow(
						items: SourceAppsView.SortOption.allCases.map(\.displayName),
						selected: sortOption.displayName
					) { title in
						guard let opt = SourceAppsView.SortOption.allCases.first(where: { $0.displayName == title }) else {
							return
						}
						if sortOption == opt {
							sortAscending.toggle()
						} else {
							sortOption = opt
							sortAscending = (opt != .date)
						}
					}
				}
			}
			.padding(.horizontal, 16)
			.padding(.top, 8)
			.padding(.bottom, 20)
			.background(
				GeometryReader { geo in
					Color.clear.preference(
						key: FilterSheetContentHeightKey.self,
						value: geo.size.height
					)
				}
			)
			.onPreferenceChange(FilterSheetContentHeightKey.self) { contentH in
				guard contentH > 0 else { return }
				let next = contentH + _chromeHeight
				if abs(next - _sheetHeight) > 1 {
					_sheetHeight = next
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
			.navigationTitle(.localized("Filter"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button {
						dismiss()
					} label: {
						Image(systemName: "xmark.circle.fill")
							.symbolRenderingMode(.hierarchical)
							.foregroundStyle(.secondary)
							.font(.title3)
					}
					.accessibilityLabel(.localized("Close"))
				}
			}
		}
		.presentationDetents([.height(_sheetHeight)])
		.presentationDragIndicator(.visible)
		.presentationContentInteraction(.scrolls)
	}
	
	private var _allLabel: String { .localized("All") }
	
	private var selectedCategoryTitle: String {
		selectedCategory ?? _allLabel
	}
	
	@ViewBuilder
	private func _section<Content: View>(
		title: String,
		@ViewBuilder content: () -> Content
	) -> some View {
		VStack(alignment: .leading, spacing: 10) {
			Text(title)
				.font(.subheadline.weight(.semibold))
				.foregroundStyle(.secondary)
			content()
		}
	}
	
	private func _chipRow(
		items: [String],
		selected: String,
		onSelect: @escaping (String) -> Void
	) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 8) {
				ForEach(items, id: \.self) { item in
					Button {
						onSelect(item)
					} label: {
						Text(item)
							.font(.subheadline.weight(.medium))
							.foregroundStyle(item == selected ? Color.primary : Color.secondary)
							.padding(.horizontal, 14)
							.padding(.vertical, 8)
							.background(
								RoundedRectangle(cornerRadius: 10, style: .continuous)
									.fill(item == selected ? Color(uiColor: .systemBackground) : Color(uiColor: .tertiarySystemFill))
									.shadow(color: item == selected ? .black.opacity(0.08) : .clear, radius: 3, y: 1)
							)
					}
					.buttonStyle(.plain)
				}
			}
			.padding(.vertical, 2)
		}
	}
}
