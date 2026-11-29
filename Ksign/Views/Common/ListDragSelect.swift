//
//  ListDragSelect.swift
//  Feather
//
//  Edit-mode vertical drag to multi-select.
//  - Row frames: UIKit layout → Binding（不依赖 PreferenceKey / NBListAdaptable）
//  - Gesture: attach UIPan to the list’s UIScrollView（可与滚动同时识别）
//

import SwiftUI
import UIKit

extension View {
	/// Publish this row’s global frame into `frames` (updates on scroll/layout).
	func listDragSelectFrame(id: String, frames: Binding<[String: CGRect]>) -> some View {
		background(
			ListDragSelectFrameReporter(id: id, frames: frames)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.allowsHitTesting(false)
		)
	}
	
	/// 必须挂在真正的 `List` 上（不要挂在 NBListAdaptable 外壳上）。
	func listDragSelect(
		isEnabled: Bool,
		frames: Binding<[String: CGRect]>,
		selectedIds: Binding<Set<String>>,
		dragMode: Binding<Bool?>
	) -> some View {
		background(
			ListDragSelectPanInstaller(
				isEnabled: isEnabled,
				frames: frames,
				selectedIds: selectedIds,
				dragMode: dragMode
			)
			.frame(width: 0, height: 0)
			.allowsHitTesting(false)
		)
	}
}

// MARK: - Frame reporter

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
		DispatchQueue.main.async {
			var next = coordinator.frames.wrappedValue
			next.removeValue(forKey: coordinator.id)
			coordinator.frames.wrappedValue = next
		}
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
		guard rect.width > 1, rect.height > 1 else { return }
		guard abs(rect.minX - lastReported.minX) > 0.5
			|| abs(rect.minY - lastReported.minY) > 0.5
			|| abs(rect.width - lastReported.width) > 0.5
			|| abs(rect.height - lastReported.height) > 0.5
		else { return }
		lastReported = rect
		onFrame?(rect)
	}
}

// MARK: - Pan installer (on UIScrollView)

private struct ListDragSelectPanInstaller: UIViewRepresentable {
	var isEnabled: Bool
	@Binding var frames: [String: CGRect]
	@Binding var selectedIds: Set<String>
	@Binding var dragMode: Bool?
	
	func makeCoordinator() -> Coordinator {
		Coordinator()
	}
	
	func makeUIView(context: Context) -> UIView {
		let anchor = UIView(frame: .zero)
		anchor.isUserInteractionEnabled = false
		anchor.backgroundColor = .clear
		context.coordinator.attachIfNeeded(from: anchor)
		return anchor
	}
	
	func updateUIView(_ uiView: UIView, context: Context) {
		let c = context.coordinator
		c.isEnabled = isEnabled
		c.frames = $frames
		c.selectedIds = $selectedIds
		c.dragMode = $dragMode
		c.attachIfNeeded(from: uiView)
		if !isEnabled {
			c.dragMode?.wrappedValue = nil
		}
	}
	
	static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
		coordinator.detach()
	}
	
	final class Coordinator: NSObject, UIGestureRecognizerDelegate {
		var isEnabled = false
		var frames: Binding<[String: CGRect]>?
		var selectedIds: Binding<Set<String>>?
		var dragMode: Binding<Bool?>?
		
		private weak var scrollView: UIScrollView?
		private var pan: UIPanGestureRecognizer?
		private var armedSelecting: Bool?
		
		func attachIfNeeded(from anchor: UIView) {
			DispatchQueue.main.async { [weak self, weak anchor] in
				guard let self, let anchor else { return }
				guard let scroll = Self.findScrollView(from: anchor) else { return }
				if self.scrollView === scroll, self.pan != nil { return }
				self.detach()
				let pan = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
				pan.cancelsTouchesInView = false
				pan.delegate = self
				scroll.addGestureRecognizer(pan)
				self.pan = pan
				self.scrollView = scroll
			}
		}
		
		func detach() {
			if let pan, let scrollView {
				scrollView.removeGestureRecognizer(pan)
			}
			pan = nil
			scrollView = nil
			armedSelecting = nil
		}
		
		@objc private func handlePan(_ gr: UIPanGestureRecognizer) {
			guard isEnabled,
				  let frames = frames?.wrappedValue,
				  let selectedIds,
				  let dragMode
			else { return }
			
			let point = gr.location(in: nil)
			
			switch gr.state {
			case .began, .changed:
				if armedSelecting == nil {
					guard let startId = _listDragHitTest(point, frames: frames),
						  let rect = frames[startId]
					else { return }
					let leadingLimit = rect.minX + max(52, min(80, rect.width * 0.45))
					guard point.x <= leadingLimit else { return }
					
					let selecting = !selectedIds.wrappedValue.contains(startId)
					armedSelecting = selecting
					dragMode.wrappedValue = selecting
					_listDragApply(startId, selecting: selecting, selectedIds: selectedIds)
					UISelectionFeedbackGenerator().selectionChanged()
				}
				
				guard let selecting = armedSelecting else { return }
				if let id = _listDragHitTest(point, frames: frames) {
					let before = selectedIds.wrappedValue.count
					_listDragApply(id, selecting: selecting, selectedIds: selectedIds)
					if selectedIds.wrappedValue.count != before {
						UISelectionFeedbackGenerator().selectionChanged()
					}
				}
				
			case .ended, .cancelled, .failed:
				armedSelecting = nil
				dragMode.wrappedValue = nil
				
			default:
				break
			}
		}
		
		func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
			guard isEnabled, let frames = frames?.wrappedValue else { return false }
			let point = gestureRecognizer.location(in: nil)
			guard let id = _listDragHitTest(point, frames: frames),
				  let rect = frames[id]
			else { return false }
			let leadingLimit = rect.minX + max(52, min(80, rect.width * 0.45))
			return point.x <= leadingLimit
		}
		
		func gestureRecognizer(
			_ gestureRecognizer: UIGestureRecognizer,
			shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
		) -> Bool {
			true
		}
		
		private static func findScrollView(from view: UIView) -> UIScrollView? {
			var current: UIView? = view.superview
			while let c = current {
				if let scroll = c as? UIScrollView {
					return scroll
				}
				current = c.superview
			}
			// Fallback：从窗口找最近的大列表滚动视图
			guard let window = view.window else { return nil }
			return findNearestListScroll(in: window, near: view)
		}
		
		private static func findNearestListScroll(in root: UIView, near anchor: UIView) -> UIScrollView? {
			var best: (UIScrollView, CGFloat)?
			func walk(_ v: UIView) {
				if let scroll = v as? UIScrollView, scroll.bounds.height > 120, scroll.bounds.width > 120 {
					let a = anchor.convert(anchor.bounds, to: nil)
					let b = scroll.convert(scroll.bounds, to: nil)
					let dist = abs(a.midY - b.midY) + abs(a.midX - b.midX)
					if best == nil || dist < best!.1 {
						best = (scroll, dist)
					}
				}
				for child in v.subviews {
					walk(child)
				}
			}
			walk(root)
			return best?.0
		}
	}
}

// MARK: - Hit / apply

private func _listDragHitTest(_ point: CGPoint, frames: [String: CGRect]) -> String? {
	var best: (id: String, dist: CGFloat)?
	for (id, rect) in frames {
		guard rect.width > 1, rect.height > 1 else { continue }
		let padded = rect.insetBy(dx: -8, dy: 1)
		if padded.contains(point) {
			return id
		}
		if point.x >= padded.minX && point.x <= padded.maxX {
			let dist = abs(point.y - padded.midY)
			if dist <= max(padded.height * 0.8, 24) {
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
