//
//  SigningInfoPlistChangesView.swift
//  Feather
//
//  Add / replace Info.plist key-values (defaults + per-sign).
//

import SwiftUI
import UIKit
import NimbleViews

// MARK: - View
struct SigningInfoPlistChangesView: View {
	@Binding var changes: [String: String]
	/// 签名页不显示左侧图标；签名选项等页面保持显示。
	var showsLeadingIcon: Bool = true
	/// 签名页：已有默认/已填 Key-Value 时隐藏「添加」入口；设置页始终显示。
	var hidesAddWhenHasEntries: Bool = false

	private var _sortedKeys: [String] {
		changes.keys.sorted()
	}

	private var _showsAddButton: Bool {
		!hidesAddWhenHasEntries || changes.isEmpty
	}

	var body: some View {
		ForEach(_sortedKeys, id: \.self) { key in
			Button {
				_presentEditor(key: key, value: changes[key] ?? "", originalKey: key)
			} label: {
				_rowLabel(title: _displayRow(key: key, value: changes[key] ?? ""))
			}
			.buttonStyle(.borderless)
			.tint(.primary)
			.swipeActions(edge: .trailing, allowsFullSwipe: true) {
				Button(role: .destructive) {
					changes.removeValue(forKey: key)
				} label: {
					Label(.localized("Delete"), systemImage: "trash")
				}
			}
		}

		if _showsAddButton {
			Button {
				_presentEditor(key: "", value: "", originalKey: nil)
			} label: {
				_rowLabel(title: .localized("Add Key - Value"))
			}
			// plain 在部分系统会吃掉 List 左边距，改用 borderless 与 Toggle 行对齐
			.buttonStyle(.borderless)
			.tint(.primary)
		}
	}

	@ViewBuilder
	private func _rowLabel(title: String) -> some View {
		// 与 SigningOptionsView._toggle 的 Label 同结构，避免 Button+HStack 把图标/文字挤向左边
		Group {
			if showsLeadingIcon {
				Label {
					_titleWithChevron(title)
				} icon: {
					Image(systemName: "list.bullet.rectangle")
				}
			} else {
				_titleWithChevron(title)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}

	@ViewBuilder
	private func _titleWithChevron(_ title: String) -> some View {
		HStack(spacing: 8) {
			Text(title)
				.foregroundStyle(Color.primary)
				.lineLimit(1)
			Spacer(minLength: 0)
			Image(systemName: "chevron.right")
				.font(.caption.weight(.semibold))
				.foregroundStyle(.tertiary)
		}
	}

	private func _displayRow(key: String, value: String) -> String {
		"\(key)-\(value)"
	}

	/// 用 UIKit 弹窗，避免 SwiftUI `.alert` 挂在 List 行上时开关循环闪烁。
	private func _presentEditor(key: String, value: String, originalKey: String?) {
		guard let presenter = UIApplication.topViewController() else { return }
		let binding = $changes

		let alert = UIAlertController(
			title: "Info.plist",
			message: .localized("Enter a key and value to add or replace."),
			preferredStyle: .alert
		)
		alert.addTextField { field in
			field.placeholder = "Key"
			field.text = key
			field.autocorrectionType = .no
			field.autocapitalizationType = .none
			field.clearButtonMode = .whileEditing
		}
		alert.addTextField { field in
			field.placeholder = .localized("Please enter value")
			field.text = value
			field.clearButtonMode = .whileEditing
		}
		alert.addAction(UIAlertAction(title: .localized("Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: .localized("Confirm"), style: .default) { _ in
			let newKey = (alert.textFields?.first?.text ?? "")
				.trimmingCharacters(in: .whitespacesAndNewlines)
			guard !newKey.isEmpty else { return }
			let newValue = alert.textFields?.dropFirst().first?.text ?? ""
			var next = binding.wrappedValue
			if let originalKey, originalKey != newKey {
				next.removeValue(forKey: originalKey)
			}
			next[newKey] = newValue
			binding.wrappedValue = next
		})
		presenter.present(alert, animated: true)
	}
}

// MARK: - Binding helper
extension Binding where Value == Options {
	var infoPlistChangesDict: Binding<[String: String]> {
		Binding<[String: String]>(
			get: { wrappedValue.infoPlistChanges ?? [:] },
			set: { wrappedValue.infoPlistChanges = $0 }
		)
	}
}
