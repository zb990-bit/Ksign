//
//  View+compactGroupedList.swift
//  NimbleKit
//
//  Tighten Form/List spacing on newer iOS to match older compact look.
//

import SwiftUI

public extension View {
	/// 高系统 Form/List 默认更疏；收紧分区与行距，低系统不受影响。
	@ViewBuilder
	func nbCompactGroupedList() -> some View {
		if #available(iOS 17.0, *) {
			self
				.listSectionSpacing(.compact)
				.listRowSpacing(0)
				.environment(\.defaultMinListRowHeight, 40)
		} else {
			self
		}
	}
}
