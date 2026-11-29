//
//  ListDragSelect.swift
//  Feather
//
//  Edit-mode drag across rows to multi-select (leading-edge start).
//

import SwiftUI

struct ListRowFramePreferenceKey: PreferenceKey {
	static var defaultValue: [String: CGRect] = [:]
	
	static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
		value.merge(nextValue(), uniquingKeysWith: { _, new in new })
	}
}

extension View {
	/// Report this row’s frame in named space for drag-select hit testing.
	/// 用 overlay 而非 background：iOS 16 List 里 GeometryReader 作 background 易撑高行。
	func listDragSelectFrame(id: String, spaceName: String) -> some View {
		overlay(
			GeometryReader { geo in
				Color.clear.preference(
					key: ListRowFramePreferenceKey.self,
					value: [id: geo.frame(in: .named(spaceName))]
				)
			}
			.allowsHitTesting(false)
		)
	}
	
	/// Drag from the leading ~56pt to paint-select / deselect rows while editing.
	func listDragSelect(
		isEnabled: Bool,
		spaceName: String,
		frames: Binding<[String: CGRect]>,
		selectedIds: Binding<Set<String>>,
		dragMode: Binding<Bool?>,
		leadingArmWidth: CGFloat = 56
	) -> some View {
		self.coordinateSpace(name: spaceName)
			.onPreferenceChange(ListRowFramePreferenceKey.self) { frames.wrappedValue = $0 }
			.simultaneousGesture(
				DragGesture(minimumDistance: 8, coordinateSpace: .named(spaceName))
					.onChanged { value in
						guard isEnabled else { return }
						
						if dragMode.wrappedValue == nil {
							// 从左侧勾选区起滑才进入连续选择，避免和列表滚动抢手势
							guard value.startLocation.x <= leadingArmWidth else { return }
							guard let startId = _hitTest(value.startLocation, frames: frames.wrappedValue) else { return }
							let selecting = !selectedIds.wrappedValue.contains(startId)
							dragMode.wrappedValue = selecting
							_apply(startId, selecting: selecting, selectedIds: selectedIds)
						}
						
						guard let selecting = dragMode.wrappedValue else { return }
						if let id = _hitTest(value.location, frames: frames.wrappedValue) {
							_apply(id, selecting: selecting, selectedIds: selectedIds)
						}
					}
					.onEnded { _ in
						dragMode.wrappedValue = nil
					}
			)
	}
}

private func _hitTest(_ point: CGPoint, frames: [String: CGRect]) -> String? {
	for (id, rect) in frames {
		if rect.contains(point) { return id }
	}
	return nil
}

private func _apply(_ id: String, selecting: Bool, selectedIds: Binding<Set<String>>) {
	if selecting {
		if !selectedIds.wrappedValue.contains(id) {
			selectedIds.wrappedValue.insert(id)
		}
	} else if selectedIds.wrappedValue.contains(id) {
		selectedIds.wrappedValue.remove(id)
	}
}
