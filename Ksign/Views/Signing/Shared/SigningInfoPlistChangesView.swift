//
//  SigningInfoPlistChangesView.swift
//  Feather
//
//  Add / replace Info.plist key-values (defaults + per-sign).
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningInfoPlistChangesView: View {
	@Binding var changes: [String: String]
	/// 签名页不显示左侧图标；签名选项等页面保持显示。
	var showsLeadingIcon: Bool = true

	@State private var _isEditorPresented = false
	@State private var _editorKey = ""
	@State private var _editorValue = ""
	@State private var _editingOriginalKey: String?

	private var _sortedKeys: [String] {
		changes.keys.sorted()
	}

	var body: some View {
		ForEach(_sortedKeys, id: \.self) { key in
			Button {
				_openEditor(key: key, value: changes[key] ?? "")
			} label: {
				_rowLabel(title: _displayRow(key: key, value: changes[key] ?? ""))
			}
			.buttonStyle(.plain)
			.swipeActions(edge: .trailing, allowsFullSwipe: true) {
				Button(role: .destructive) {
					changes.removeValue(forKey: key)
				} label: {
					Label(.localized("Delete"), systemImage: "trash")
				}
			}
		}

		Button {
			_openEditor(key: "", value: "")
		} label: {
			_rowLabel(title: .localized("Add Key - Value"))
		}
		.buttonStyle(.plain)
		.alert("Info.plist", isPresented: $_isEditorPresented) {
			TextField("Key", text: $_editorKey)
			TextField(.localized("Please enter value"), text: $_editorValue)
			Button(.localized("Cancel"), role: .cancel) {
				_resetEditor()
			}
			Button(.localized("Confirm")) {
				_commitEditor()
			}
		} message: {
			Text(.localized("Enter a key and value to add or replace."))
		}
	}

	@ViewBuilder
	private func _rowLabel(title: String) -> some View {
		HStack {
			if showsLeadingIcon {
				Label {
					Text(title)
						.foregroundStyle(.primary)
						.lineLimit(1)
				} icon: {
					Image(systemName: "list.bullet.rectangle")
				}
			} else {
				Text(title)
					.foregroundStyle(.primary)
					.lineLimit(1)
			}
			Spacer(minLength: 8)
			Image(systemName: "chevron.right")
				.font(.caption.weight(.semibold))
				.foregroundStyle(.tertiary)
		}
		.contentShape(Rectangle())
	}
}

// MARK: - Helpers
private extension SigningInfoPlistChangesView {
	func _displayRow(key: String, value: String) -> String {
		"\(key)-\(value)"
	}

	func _openEditor(key: String, value: String) {
		_editingOriginalKey = key.isEmpty ? nil : key
		_editorKey = key
		_editorValue = value
		_isEditorPresented = true
	}

	func _resetEditor() {
		_editingOriginalKey = nil
		_editorKey = ""
		_editorValue = ""
	}

	func _commitEditor() {
		let key = _editorKey.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !key.isEmpty else {
			_resetEditor()
			return
		}
		if let original = _editingOriginalKey, original != key {
			changes.removeValue(forKey: original)
		}
		changes[key] = _editorValue
		_resetEditor()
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
