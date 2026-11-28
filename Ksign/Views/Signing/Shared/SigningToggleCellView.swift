//
//  DylibToggleView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI

struct SigningToggleCellView<T>: View {
	let title: String
	@Binding var options: T?
	let arrayKeyPath: WritableKeyPath<T, [String]>
	/// 动态库等长路径列表：更紧凑、字号略小
	var compact: Bool = false
	
	var body: some View {
		Toggle(isOn: Binding(
			get: {
				guard let options = options else { return false }
				return !options[keyPath: arrayKeyPath].contains(title)
			},
			set: { isOn in
				if isOn {
					_removeItem()
				} else {
					_addItem()
				}
			}
		)) {
			Text(title)
				.font(compact ? .footnote : .body)
				.lineLimit(compact ? 2 : nil)
				.minimumScaleFactor(compact ? 0.85 : 1)
		}
	}
	
	private func _removeItem() {
		guard var opts = options else { return }
		opts[keyPath: arrayKeyPath].removeAll { $0 == title }
		options = opts
	}
	
	private func _addItem() {
		guard var opts = options else { return }
		if !opts[keyPath: arrayKeyPath].contains(title) {
			opts[keyPath: arrayKeyPath].append(title)
		}
		options = opts
	}
}
