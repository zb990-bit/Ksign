//
//  PluginInjectionEditorView.swift
//  Ksign
//
//  Shared UI for injection path/folder/extensions + selecting Tweaks-directory plugins.
//

import SwiftUI
import NimbleViews

/// Edits inject parameters and a list of plugin basenames under the Tweaks directory.
struct PluginInjectionEditorView: View {
	@Binding var injectPath: Options.InjectPath
	@Binding var injectFolder: Options.InjectFolder
	@Binding var injectIntoExtensions: Bool
	/// Selected plugin basenames (under Tweaks directory).
	@Binding var selectedFileNames: [String]

	var navigationTitle: String = .localized("Tweaks")
	var showsInjectionSettings: Bool = true

	@State private var _isAddingPresenting = false
	@State private var _tweaksInDirectory: [URL] = []

	private var _selectedURLs: [URL] {
		let dir = FileManager.default.tweaks
		return selectedFileNames.compactMap { name in
			let url = dir.appendingPathComponent(name)
			return FileManager.default.fileExists(atPath: url.path) ? url : nil
		}
	}

	private var _selectedNameSet: Set<String> {
		Set(selectedFileNames)
	}

	var body: some View {
		NBList(navigationTitle) {
			if showsInjectionSettings {
				NBSection(.localized("Injection")) {
					Picker(selection: $injectPath) {
						ForEach(Options.InjectPath.allCases, id: \.rawValue) { path in
							Text(path.localizedDescription).tag(path)
						}
					} label: {
						Label(.localized("Injection Path"), systemImage: "doc.badge.gearshape")
					}
					Picker(selection: $injectFolder) {
						ForEach(Options.InjectFolder.allCases, id: \.rawValue) { folder in
							Text(folder.localizedDescription).tag(folder)
						}
					} label: {
						Label(.localized("Injection Folder"), systemImage: "folder.badge.gearshape")
					}
					Toggle(isOn: $injectIntoExtensions) {
						Label(.localized("Inject into Extensions"), systemImage: "syringe")
					}
				}
			}

			if !selectedFileNames.isEmpty {
				NBSection(.localized("Added Tweaks")) {
					ForEach(selectedFileNames, id: \.self) { name in
						_selectedRow(name: name)
					}
				}
			}

			if !_tweaksInDirectory.isEmpty {
				NBSection(.localized("Available Tweaks")) {
					ForEach(_tweaksInDirectory, id: \.absoluteString) { tweak in
						_availableRow(tweak: tweak)
					}
				}
			}
		}
		.overlay(alignment: .center) {
			if selectedFileNames.isEmpty && _tweaksInDirectory.isEmpty {
				if #available(iOS 17, *) {
					ContentUnavailableView {
						Label(.localized("No Tweaks"), systemImage: "gear.badge.questionmark")
					} description: {
						Text(.localized("Importing your .dylib, .deb or .framework files \n These will also be automatically added to Tweaks folder"))
					} actions: {
						Button {
							_isAddingPresenting = true
						} label: {
							Text(.localized("Import")).bg()
						}
					}
				} else {
					Text(.localized("Importing your .dylib, .deb or .framework files \n These will also be automatically added to Tweaks folder"))
						.foregroundColor(.secondary)
						.frame(maxWidth: .infinity, alignment: .center)
						.padding()
				}
			}
		}
		.navigationTitle(navigationTitle)
		.listStyle(.plain)
		.toolbar {
			NBToolbarButton(
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_isAddingPresenting = true
			}
		}
		.sheet(isPresented: $_isAddingPresenting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.item],
				allowsMultipleSelection: true,
				onDocumentsPicked: { urls in
					_importTweaks(urls: urls)
				}
			)
		}
		.onAppear(perform: _loadTweaks)
	}

	@ViewBuilder
	private func _selectedRow(name: String) -> some View {
		let url = FileManager.default.tweaks.appendingPathComponent(name)
		let exists = FileManager.default.fileExists(atPath: url.path)
		HStack {
			Text(name)
				.lineLimit(2)
				.frame(maxWidth: .infinity, alignment: .leading)
			if !exists {
				Text(.localized("Missing"))
					.font(.caption)
					.foregroundStyle(.orange)
			}
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button(role: .destructive) {
				selectedFileNames.removeAll { $0 == name }
				if exists {
					try? FileManager.default.removeItem(at: url)
				}
				_loadTweaks()
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
	}

	@ViewBuilder
	private func _availableRow(tweak: URL) -> some View {
		let name = tweak.lastPathComponent
		HStack {
			Text(name)
				.lineLimit(2)
				.frame(maxWidth: .infinity, alignment: .leading)
			Toggle("", isOn: Binding(
				get: { _selectedNameSet.contains(name) },
				set: { on in
					if on {
						if !selectedFileNames.contains(name) {
							selectedFileNames.append(name)
						}
					} else {
						selectedFileNames.removeAll { $0 == name }
					}
				}
			))
			.labelsHidden()
		}
		.swipeActions(edge: .trailing, allowsFullSwipe: true) {
			Button(role: .destructive) {
				do {
					try FileManager.default.removeItem(at: tweak)
					selectedFileNames.removeAll { $0 == name }
					_loadTweaks()
				} catch {
					print("Error deleting tweak: \(error)")
				}
			} label: {
				Label(.localized("Delete"), systemImage: "trash")
			}
		}
	}

	private func _loadTweaks() {
		let tweaksDir = FileManager.default.tweaks
		guard let files = try? FileManager.default.contentsOfDirectory(
			at: tweaksDir,
			includingPropertiesForKeys: nil
		) else {
			_tweaksInDirectory = []
			return
		}
		_tweaksInDirectory = files.filter { url in
			let ext = url.pathExtension.lowercased()
			return ext == "dylib" || ext == "deb" || ext == "framework" || ext == "bundle"
		}
		.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
	}

	private func _importTweaks(urls: [URL]) {
		guard !urls.isEmpty else { return }
		let tweaksDir = FileManager.default.tweaks
		do {
			try FileManager.default.createDirectoryIfNeeded(at: tweaksDir)
		} catch {
			print("Error creating tweaks directory: \(error)")
			return
		}

		let allowedExtensions = Set(["dylib", "deb", "framework", "bundle"])
		for url in urls {
			let ext = url.pathExtension.lowercased()
			guard allowedExtensions.contains(ext) else { continue }
			let destinationURL = tweaksDir.appendingPathComponent(url.lastPathComponent)
			do {
				if FileManager.default.fileExists(atPath: destinationURL.path) {
					try FileManager.default.removeItem(at: destinationURL)
				}
				try FileManager.default.copyItem(at: url, to: destinationURL)
				let name = destinationURL.lastPathComponent
				if !selectedFileNames.contains(name) {
					selectedFileNames.append(name)
				}
			} catch {
				print("Error copying tweak file: \(error)")
			}
		}
		_loadTweaks()
	}
}
