//
//  ListDragSelect.swift
//  Feather
//
//  Edit-mode vertical drag to multi-select.
//  Frames via UIView layout (Binding) — PreferenceKey often drops outside NBListAdaptable.
//

import SwiftUI
import UIKit

extension View {
	/// Publish this row’s global frame into `frames` (updates on scroll/layout).
	func listDragSelectFrame(id: String, frames: Binding<[String: CGRect]>) -> some View {
		background(
			ListDragSelectFrameReporter(id: id, frames: frames)
				.allowsHitTesting(false)
		)
	}
	
	/// 编辑态：从行左侧勾选区纵向拖动 → 连续勾选/取消。不影响纵向滚动与普通点击。
	func listDragSelect(
		isEnabled: Bool,
		frames: Binding<[String: CGRect]>,
		selectedIds: Binding<Set<String>>,
		dragMode: Binding<Bool?>
	) -> some View {
		simultaneousGesture(
			DragGesture(minimumDistance: 10, coordinateSpace: .global)
				.onChanged { value in
					guard isEnabled else { return }
					
					let dx = abs(value.translation.width)
					let dy = abs(value.translation.height)
					
					if dragMode.wrappedValue == nil {
						guard dy > dx, dy >= 10 else { return }
						guard let startId = _listDragHitTest(value.startLocation, frames: frames.wrappedValue) else { return }
						guard let rect = frames.wrappedValue[startId] else { return }
						let leadingLimit = rect.minX + max(52, min(72, rect.width * 0.4))
						guard value.startLocation.x <= leadingLimit else { return }
						
						let selecting = !selectedIds.wrappedValue.contains(startId)
						dragMode.wrappedValue = selecting
						_listDragApply(startId, selecting: selecting, selectedIds: selectedIds)
						UISelectionFeedbackGenerator().selectionChanged()
					}
					
					guard let selecting = dragMode.wrappedValue else { return }
					if let id = _listDragHitTest(value.location, frames: frames.wrappedValue) {
						let before = selectedIds.wrappedValue.count
						_listDragApply(id, selecting: selecting, selectedIds: selectedIds)
						if selectedIds.wrappedValue.count != before {
							UISelectionFeedbackGenerator().selectionChanged()
						}
					}
				}
				.onEnded { _ in
					dragMode.wrappedValue = nil
				}
		)
	}
}

// MARK: - Frame reporter (UIKit layout)

private struct ListDragSelectFrameReporter: UIViewRepresentable {
	let id: String
	@Binding var frames: [String: CGRect]
	
	func makeCoordinator() -> Coordinator {
		Coordinator(id: id, frames: $frames)
	}
	
	func makeUIView(context: Context) -> ListDragSelectFrameView {
		let view = ListDragSelectFrameView()
		view.isUserInteractionEnabled = false
		view.backgroundColor = .clear
		view.onFrame = { [weak coordinator = context.coordinator] rect in
			coordinator?.publish(rect)
		}
		return view
	}
	
	func updateUIView(_ uiView: ListDragSelectFrameView, context: Context) {
		context.coordinator.id = id
		context.coordinator.frames = $frames
		uiView.onFrame = { [weak coordinator = context.coordinator] rect in
			coordinator?.publish(rect)
		}
		uiView.setNeedsLayout()
	}
	
	static func dismantleUIView(_ uiView: ListDragSelectFrameView, coordinator: Coordinator) {
		uiView.onFrame = nil
	}
	
	final class Coordinator {
		var id: String
		var frames: Binding<[String: CGRect]>
		
		init(id: String, frames: Binding<[String: CGRect]>) {
			self.id = id
			self.frames = frames
		}
		
		func publish(_ rect: CGRect) {
			DispatchQueue.main.async { [weak self] in
				guard let self else { return }
				if self.frames.wrappedValue[self.id] != rect {
					self.frames.wrappedValue[self.id] = rect
				}
			}
		}
	}
}

private final class ListDragSelectFrameView: UIView {
	var onFrame: ((CGRect) -> Void)?
	private var lastReported: CGRect = .null
	
	override func layoutSubviews() {
		super.layoutSubviews()
		guard window != nil, bounds.width > 1, bounds.height > 1 else { return }
		let rect = convert(bounds, to: nil)
		guard rect != lastReported else { return }
		lastReported = rect
		onFrame?(rect)
	}
}

// MARK: - Hit / apply

private func _listDragHitTest(_ point: CGPoint, frames: [String: CGRect]) -> String? {
	var best: (id: String, dist: CGFloat)?
	for (id, rect) in frames {
		let padded = rect.insetBy(dx: -12, dy: 2)
		if padded.contains(point) {
			return id
		}
		if point.x >= padded.minX && point.x <= padded.maxX {
			let dist = abs(point.y - padded.midY)
			if dist <= max(padded.height * 0.75, 22) {
				if best == nil || dist < best!.dist {
					best = (id, dist)
				}
			}
		}
	}
	return best?.id
}

private func _listDragApply(_ id: String, selecting: Bool, selectedIds: Binding<Set<String>>) {
	if selecting {
		selectedIds.wrappedValue.insert(id)
	} else {
		selectedIds.wrappedValue.remove(id)
	}
}
