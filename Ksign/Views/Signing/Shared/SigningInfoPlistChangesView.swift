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

	@State private var _isEditorPresented = false
	@State private var _editorKey = ""
	@State private var _editorValue = ""
	@State private var _editingOriginalKey: String?

	private var _sortedKeys: [String] {
		changes.keys.sorted()
	}

	var body: some View {
		Section {
			ForEach(_sortedKeys, id: \.self) { key in
				Button {
					_openEditor(key: key, value: changes[key] ?? "")
				} label: {
					HStack {
						Text(_displayRow(key: key, value: changes[key] ?? ""))
							.foregroundStyle(.primary)
							.lineLimit(1)
						Spacer(minLength: 8)
						Image(systemName: "chevron.right")
							.font(.caption.weight(.semibold))
							.foregroundStyle(.tertiary)
					}
				}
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
				HStack {
					Text(.localized("Add Key - Value"))
						.foregroundStyle(.primary)
					Spacer(minLength: 8)
					Image(systemName: "chevron.right")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.tertiary)
				}
			}
		} header: {
			Text(.localized("Add or replace Info.plist content"))
		}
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
			Text(.localized("Add or replace Info.plist content"))
		}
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
