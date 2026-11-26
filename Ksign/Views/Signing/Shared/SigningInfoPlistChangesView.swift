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

	private var _sortedKeys: [String] {
		changes.keys.sorted()
	}

	var body: some View {
		ForEach(_sortedKeys, id: \.self) { key in
			NavigationLink {
				SigningInfoPlistPairEditorView(
					changes: $changes,
					initialKey: key,
					initialValue: changes[key] ?? "",
					originalKey: key
				)
			} label: {
				_rowLabel(title: _displayRow(key: key, value: changes[key] ?? ""))
			}
			.swipeActions(edge: .trailing, allowsFullSwipe: true) {
				Button(role: .destructive) {
					changes.removeValue(forKey: key)
				} label: {
					Label(.localized("Delete"), systemImage: "trash")
				}
			}
		}

		NavigationLink {
			SigningInfoPlistPairEditorView(
				changes: $changes,
				initialKey: "",
				initialValue: "",
				originalKey: nil
			)
		} label: {
			_rowLabel(title: .localized("Add Key - Value"))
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
		}
	}

	private func _displayRow(key: String, value: String) -> String {
		"\(key)-\(value)"
	}
}

// MARK: - Editor
private struct SigningInfoPlistPairEditorView: View {
	@Environment(\.dismiss) private var dismiss
	@Binding var changes: [String: String]

	let initialKey: String
	let initialValue: String
	let originalKey: String?

	@State private var keyText: String = ""
	@State private var valueText: String = ""

	private var canSave: Bool {
		!keyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
	}

	var body: some View {
		Form {
			Section {
				TextField("Key", text: $keyText)
					.autocorrectionDisabled()
					.textInputAutocapitalization(.never)
				TextField(.localized("Please enter value"), text: $valueText)
			} footer: {
				Text(.localized("Enter a key and value to add or replace."))
			}
		}
		.navigationTitle("Info.plist")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			ToolbarItem(placement: .cancellationAction) {
				Button(.localized("Cancel")) {
					dismiss()
				}
			}
			ToolbarItem(placement: .confirmationAction) {
				Button(.localized("Confirm")) {
					_commit()
				}
				.disabled(!canSave)
			}
		}
		.onAppear {
			if keyText.isEmpty && valueText.isEmpty {
				keyText = initialKey
				valueText = initialValue
			}
		}
	}

	private func _commit() {
		let key = keyText.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !key.isEmpty else { return }
		if let original = originalKey, original != key {
			changes.removeValue(forKey: original)
		}
		changes[key] = valueText
		dismiss()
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
