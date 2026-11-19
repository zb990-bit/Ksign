//
//  PluginGroupsView.swift
//  Ksign
//
//  Manage preset plugin inject groups in Signing Options.
//

import SwiftUI
import NimbleViews

// MARK: - Groups list

struct PluginGroupsView: View {
	@StateObject private var _optionsManager = OptionsManager.shared
	@State private var _editingGroup: PluginInjectGroup?
	@State private var _isCreating = false

	private var _groups: [PluginInjectGroup] {
		_optionsManager.options.effectivePluginGroups
	}

	var body: some View {
		NBList(.localized("Plugin Groups")) {
			Section {
				Picker(selection: Binding(
					get: { _optionsManager.options.defaultPluginGroupId ?? "" },
					set: { newValue in
						_optionsManager.setDefaultPluginGroup(id: newValue.isEmpty ? nil : newValue)
					}
				)) {
					Text(.localized("None")).tag("")
					ForEach(_groups) { group in
						Text(group.name).tag(group.id)
					}
				} label: {
					Label(.localized("Default Group"), systemImage: "star")
				}
			} footer: {
				Text(.localized("Applied automatically when you start signing an app."))
			}

			Section {
				if _groups.isEmpty {
					Text(.localized("No plugin groups yet. Tap + to create one."))
						.foregroundStyle(.secondary)
				} else {
					ForEach(_groups) { group in
						NavigationLink {
							PluginGroupEditorView(group: group) { updated in
								_optionsManager.upsertPluginGroup(updated)
							}
						} label: {
							VStack(alignment: .leading, spacing: 4) {
								HStack {
									Text(group.name)
									if group.id == _optionsManager.options.defaultPluginGroupId {
										Image(systemName: "star.fill")
											.font(.caption)
											.foregroundStyle(.orange)
									}
								}
								Text(_subtitle(for: group))
									.font(.caption)
									.foregroundStyle(.secondary)
							}
						}
						.swipeActions(edge: .trailing, allowsFullSwipe: true) {
							Button(role: .destructive) {
								_optionsManager.deletePluginGroup(id: group.id)
							} label: {
								Label(.localized("Delete"), systemImage: "trash")
							}
						}
					}
				}
			}
		}
		.toolbar {
			NBToolbarButton(
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_isCreating = true
			}
		}
		.navigationDestination(isPresented: $_isCreating) {
			PluginGroupEditorView(group: .make(name: .localized("New Group"))) { created in
				_optionsManager.upsertPluginGroup(created)
				_isCreating = false
			}
		}
	}

	private func _subtitle(for group: PluginInjectGroup) -> String {
		let count = group.pluginFileNames.count
		let path = "\(group.injectPath.rawValue)\(group.injectFolder.rawValue)"
		return "\(count) · \(path)"
	}
}

// MARK: - Group editor

struct PluginGroupEditorView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var _group: PluginInjectGroup
	private let _onSave: (PluginInjectGroup) -> Void

	init(group: PluginInjectGroup, onSave: @escaping (PluginInjectGroup) -> Void) {
		__group = State(initialValue: group)
		_onSave = onSave
	}

	var body: some View {
		Form {
			Section {
				TextField(.localized("Group Name"), text: $_group.name)
			}

			Section {
				NavigationLink {
					PluginInjectionEditorView(
						injectPath: $_group.injectPath,
						injectFolder: $_group.injectFolder,
						injectIntoExtensions: $_group.injectIntoExtensions,
						selectedFileNames: $_group.pluginFileNames,
						navigationTitle: .localized("Tweaks")
					)
				} label: {
					HStack {
						Label(.localized("Plugins"), systemImage: "puzzlepiece.extension")
						Spacer()
						Text("\(_group.pluginFileNames.count)")
							.foregroundStyle(.secondary)
					}
				}
			} footer: {
				Text(.localized("Configure injection path and which plugins belong to this group."))
			}

			Section(.localized("Injection")) {
				Picker(selection: $_group.injectPath) {
					ForEach(Options.InjectPath.allCases, id: \.rawValue) { path in
						Text(path.localizedDescription).tag(path)
					}
				} label: {
					Label(.localized("Injection Path"), systemImage: "doc.badge.gearshape")
				}
				Picker(selection: $_group.injectFolder) {
					ForEach(Options.InjectFolder.allCases, id: \.rawValue) { folder in
						Text(folder.localizedDescription).tag(folder)
					}
				} label: {
					Label(.localized("Injection Folder"), systemImage: "folder.badge.gearshape")
				}
				Toggle(isOn: $_group.injectIntoExtensions) {
					Label(.localized("Inject into Extensions"), systemImage: "syringe")
				}
			}
		}
		.navigationTitle(_group.name.isEmpty ? .localized("Plugin Group") : _group.name)
		.toolbar {
			NBToolbarButton(
				.localized("Save"),
				style: .text,
				placement: .confirmationAction
			) {
				var trimmed = _group
				trimmed.name = trimmed.name.trimmingCharacters(in: .whitespacesAndNewlines)
				if trimmed.name.isEmpty {
					trimmed.name = .localized("New Group")
				}
				_onSave(trimmed)
				dismiss()
			}
		}
	}
}
