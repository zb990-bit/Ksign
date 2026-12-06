//
//  SigningInfoPlistChangesView.swift
//  Feather
//
//  Add / replace Info.plist key-values (defaults + per-sign).
//  Single-row entry → detail editor (no one-row-per-key in parent lists).
//

import SwiftUI
import UIKit
import NimbleViews

// MARK: - Entry (single row)
struct SigningInfoPlistChangesView: View {
	@Binding var changes: [String: String]
	/// 签名页不显示左侧图标；签名选项等页面保持显示。
	var showsLeadingIcon: Bool = true

	private var _count: Int { changes.count }

	var body: some View {
		NavigationLink {
			SigningInfoPlistChangesEditorView(changes: $changes)
				.navigationTitle(.localized("Key - Value"))
		} label: {
			Group {
				if showsLeadingIcon {
					Label {
						_titleRow
					} icon: {
						Image(systemName: "list.bullet.rectangle")
					}
				} else {
					_titleRow
				}
			}
		}
	}

	@ViewBuilder
	private var _titleRow: some View {
		HStack {
			Text(.localized("Key - Value"))
			Spacer(minLength: 0)
			if _count > 0 {
				Text("\(_count)")
					.foregroundStyle(.secondary)
			}
		}
	}
}

// MARK: - Editor (detail)
struct SigningInfoPlistChangesEditorView: View {
	@Binding var changes: [String: String]

	private var _sortedKeys: [String] {
		changes.keys.sorted()
	}

	var body: some View {
		List {
			Section {
				ForEach(_sortedKeys, id: \.self) { key in
					Button {
						_presentEditor(key: key, value: changes[key] ?? "", originalKey: key)
					} label: {
						HStack(spacing: 8) {
							Text(_displayRow(key: key, value: changes[key] ?? ""))
								.foregroundStyle(Color.primary)
								.lineLimit(1)
							Spacer(minLength: 0)
							Image(systemName: "chevron.right")
								.font(.caption.weight(.semibold))
								.foregroundStyle(.tertiary)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.contentShape(Rectangle())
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

				Button {
					_presentEditor(key: "", value: "", originalKey: nil)
				} label: {
					HStack(spacing: 8) {
						Text(.localized("Add Key - Value"))
							.foregroundStyle(Color.primary)
						Spacer(minLength: 0)
						Image(systemName: "plus.circle")
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
					.contentShape(Rectangle())
				}
				.buttonStyle(.borderless)
				.tint(.primary)
			} footer: {
				Text(.localized("Add or replace Info.plist content"))
			}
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
