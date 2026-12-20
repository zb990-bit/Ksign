//
//  SigningOptionsDylibSharedView.swift
//  Feather
//
//  Created by samara on 19.04.2025.
//

import SwiftUI
import NimbleViews
import Zsign

// MARK: - View
struct SigningDylibView: View {
	@State private var _dylibs: [String] = []
	@State private var _hiddenDylibCount: Int = 0
	@State private var _expandedPaths: Set<String> = []

	var app: AppInfoPresentable
	@Binding var options: Options?

	private var _isReadOnly: Bool { options == nil }

	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				Text("签名时从新包中删除所选插件，应用库原包保留。")
					.font(.footnote)
					.foregroundStyle(.secondary)
					.padding(.horizontal, 4)

				Text("可单独移除 · \(_dylibs.count)")
					.font(.subheadline.weight(.semibold))
					.padding(.horizontal, 4)

				if _dylibs.isEmpty {
					Text("没有可单独移除的插件")
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(16)
						.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
				} else {
					VStack(spacing: 0) {
						ForEach(Array(_dylibs.enumerated()), id: \.element) { index, dylib in
							_pluginRow(dylib)
							if index < _dylibs.count - 1 {
								Divider()
									.padding(.leading, 58)
							}
						}
					}
					.background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
				}

				if _hiddenDylibCount > 0 {
					Text(verbatim: .localized("%lld required system dylibs not shown", arguments: _hiddenDylibCount))
						.font(.footnote)
						.foregroundStyle(.secondary)
						.padding(.horizontal, 4)
				}
			}
			.padding(.horizontal, 16)
			.padding(.vertical, 12)
		}
		.background(Color(.systemGroupedBackground))
		.navigationTitle(.localized("Existing Dylibs"))
		.navigationBarTitleDisplayMode(.inline)
		.onAppear(perform: _loadDylibs)
	}
}

// MARK: - Rows
private extension SigningDylibView {
	@ViewBuilder
	func _pluginRow(_ path: String) -> some View {
		let removed = _isRemoved(path)
		let expanded = _expandedPaths.contains(path)
		let isFramework = path.contains(".framework")

		VStack(alignment: .leading, spacing: 8) {
			HStack(alignment: .center, spacing: 12) {
				Image(systemName: isFramework ? "shippingbox" : "doc.badge.gearshape")
					.font(.system(size: 18, weight: .semibold))
					.foregroundStyle(Color.accentColor)
					.frame(width: 28, height: 28)

				VStack(alignment: .leading, spacing: 3) {
					Text(_displayName(for: path))
						.font(.body.weight(.semibold))
						.foregroundStyle(removed ? .secondary : .primary)
						.lineLimit(1)
						.truncationMode(.tail)

					Text(isFramework ? "框架 · 主程序加载" : "动态库 · 主程序加载")
						.font(.caption)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
				.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

				Spacer(minLength: 8)

				Button {
					_toggleExpanded(path)
				} label: {
					Image(systemName: expanded ? "chevron.up" : "chevron.down")
						.font(.footnote.weight(.semibold))
						.foregroundStyle(.secondary)
						.frame(width: 28, height: 28)
						.contentShape(Rectangle())
				}
				.buttonStyle(.plain)

				if !_isReadOnly {
					Button {
						_toggleRemoved(path)
					} label: {
						Text(removed ? "恢复" : "移除")
							.font(.subheadline.weight(.semibold))
							.foregroundStyle(removed ? Color.secondary : Color.white)
							.padding(.horizontal, 12)
							.padding(.vertical, 6)
							.background(
								removed ? Color.secondary.opacity(0.16) : Color.red,
								in: Capsule()
							)
					}
					.buttonStyle(.plain)
				}
			}

			if expanded {
				Text(path)
					.font(.caption.monospaced())
					.foregroundStyle(.secondary)
					.textSelection(.enabled)
					.padding(.leading, 40)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 14)
		.opacity(removed ? 0.72 : 1)
	}

	func _displayName(for path: String) -> String {
		let name = (path as NSString).lastPathComponent
		return name.isEmpty ? path : name
	}

	func _isRemoved(_ path: String) -> Bool {
		options?.disInjectionFiles.contains(path) == true
	}

	func _toggleExpanded(_ path: String) {
		if _expandedPaths.contains(path) {
			_expandedPaths.remove(path)
		} else {
			_expandedPaths.insert(path)
		}
	}

	func _toggleRemoved(_ path: String) {
		guard var opts = options else { return }
		if opts.disInjectionFiles.contains(path) {
			opts.disInjectionFiles.removeAll { $0 == path }
		} else {
			opts.disInjectionFiles.append(path)
		}
		options = opts
	}
}

// MARK: - Load
private extension SigningDylibView {
	func _loadDylibs() {
		guard let path = Storage.shared.getAppDirectory(for: app) else { return }

		let bundle = Bundle(url: path)
		let execPath = path.appendingPathComponent(bundle?.exec ?? "").relativePath

		let allDylibs = Zsign.listDylibs(appExecutable: execPath).map { $0 as String }
		let removable = allDylibs.filter { $0.hasPrefix("@rpath") || $0.hasPrefix("@executable_path") }

		// 新注入通常追加在加载命令末尾，倒序后最新的排在上面
		_dylibs = Array(removable.reversed())
		_hiddenDylibCount = allDylibs.count - removable.count
	}
}
