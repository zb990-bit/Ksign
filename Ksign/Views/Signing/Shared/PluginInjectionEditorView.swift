//
//  PluginInjectionEditorView.swift
//  Ksign
//
//  Shared UI for injection path/folder/extensions + selecting Tweaks-directory plugins.
//

import SwiftUI
import UniformTypeIdentifiers
import NimbleViews
import Zip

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
				allowedContentTypes: _pluginImportTypes,
				allowsMultipleSelection: _allowsMultiplePluginSelection,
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

	/// iOS 17 及以上多选时，系统会把 package（.framework / .bundle）置灰。
	/// 改成一次选一个，整包可以点中；要加多个就再点一次加号。iOS 16 仍可多选。
	private var _allowsMultiplePluginSelection: Bool {
		if #available(iOS 17, *) {
			return false
		}
		return true
	}

	/// 不用 public.item，也不用系统的 com.apple.framework，避免 iOS 17+ 点进目录。
	/// .dylib 实际是 unix 可执行文件，符合 public.data；.framework 按 package 整包选中。
	private var _pluginImportTypes: [UTType] {
		let types: [UTType] = [
			.data,
			.package,
			.tweakFramework,
			.tweakBundle,
			.dylib,
			.deb,
			.zip,
		]
		var seen = Set<String>()
		return types.filter { seen.insert($0.identifier).inserted }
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

		var seen = Set<String>()
		for url in urls {
			let started = url.startAccessingSecurityScopedResource()
			_importOne(url, into: tweaksDir, seen: &seen)
			if started {
				url.stopAccessingSecurityScopedResource()
			}
		}
		_loadTweaks()
	}

	private func _importOne(_ url: URL, into tweaksDir: URL, seen: inout Set<String>) {
		if let bundle = _enclosingPluginBundle(of: url) {
			let bundleAccess = bundle.startAccessingSecurityScopedResource()
			let key = bundle.lastPathComponent.lowercased()
			_copyPlugin(from: bundle, to: tweaksDir, seen: &seen)
			if bundleAccess {
				bundle.stopAccessingSecurityScopedResource()
			}
			let pickedBundle = bundle.standardizedFileURL.resolvingSymlinksInPath().path
				== url.standardizedFileURL.resolvingSymlinksInPath().path
			if seen.contains(key) || pickedBundle {
				return
			}
		}

		let ext = url.pathExtension.lowercased()
		// 远程插件是压缩包；手动选到 .framework/.zip 文件时同样先解出整个包。
		if ext == "zip" || ((ext == "framework" || ext == "bundle") && !_isDirectory(url)) {
			let extracted = _unzipPluginPayloads(at: url)
			defer { _removeTweakZipRoot(of: extracted.first) }
			for item in extracted {
				if let bundle = _enclosingPluginBundle(of: item) {
					_copyPlugin(from: bundle, to: tweaksDir, seen: &seen)
				} else {
					_copyPlugin(from: item, to: tweaksDir, seen: &seen)
				}
			}
			return
		}

		guard ext == "dylib" || ext == "deb" else { return }
		_copyPlugin(from: url, to: tweaksDir, seen: &seen)
	}

	/// 选中包本身，或点进包内的可执行文件 / Info.plist 时，都回到 .framework / .bundle 根目录。
	private func _enclosingPluginBundle(of url: URL) -> URL? {
		var current = url.standardizedFileURL.resolvingSymlinksInPath()
		for _ in 0..<8 {
			let ext = current.pathExtension.lowercased()
			if ext == "framework" || ext == "bundle", _isDirectory(current) {
				return current
			}
			let parent = current.deletingLastPathComponent()
			if parent.path == current.path { break }
			current = parent
		}
		return nil
	}

	private func _isDirectory(_ url: URL) -> Bool {
		var isDir: ObjCBool = false
		return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
	}

	private func _copyPlugin(from source: URL, to tweaksDir: URL, seen: inout Set<String>) {
		let name = source.lastPathComponent
		let key = name.lowercased()
		guard seen.insert(key).inserted else { return }
		let destinationURL = tweaksDir.appendingPathComponent(name)
		do {
			try _coordinatedCopy(from: source, to: destinationURL)
			if !selectedFileNames.contains(name) {
				selectedFileNames.append(name)
			}
		} catch {
			seen.remove(key)
			print("Error copying tweak file: \(error)")
		}
	}

	private func _coordinatedCopy(from source: URL, to destination: URL) throws {
		var coordError: NSError?
		var copyError: Error?
		NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordError) { readURL in
			do {
				if FileManager.default.fileExists(atPath: destination.path) {
					try FileManager.default.removeItem(at: destination)
				}
				try FileManager.default.copyItem(at: readURL, to: destination)
			} catch {
				copyError = error
			}
		}
		if let coordError { throw coordError }
		if let copyError { throw copyError }
	}

	private func _unzipPluginPayloads(at zipURL: URL) -> [URL] {
		let out = FileManager.default.temporaryDirectory
			.appendingPathComponent("TweakZip_\(UUID().uuidString)", isDirectory: true)
		do {
			try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
			try Zip.unzipFile(zipURL, destination: out, overwrite: true, password: nil, progress: nil)
		} catch {
			print("Error unzipping tweak: \(error)")
			try? FileManager.default.removeItem(at: out)
			return []
		}
		let found = _collectInjectables(in: out)
		if found.isEmpty {
			try? FileManager.default.removeItem(at: out)
		}
		return found
	}

	private func _removeTweakZipRoot(of url: URL?) {
		guard var current = url else { return }
		while !current.lastPathComponent.hasPrefix("TweakZip_") {
			let parent = current.deletingLastPathComponent()
			if parent.path == current.path { return }
			current = parent
		}
		try? FileManager.default.removeItem(at: current)
	}

	/// 与远程插件一致：优先整个 .framework / .bundle 目录，不再拆进包内文件。
	private func _collectInjectables(in root: URL) -> [URL] {
		guard let enumerator = FileManager.default.enumerator(
			at: root,
			includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
			options: [.skipsHiddenFiles]
		) else { return [] }

		var bundles: [URL] = []
		var files: [URL] = []
		for case let url as URL in enumerator {
			let name = url.lastPathComponent
			if name.hasPrefix(".") || name == "__MACOSX" || url.pathComponents.contains("__MACOSX") {
				continue
			}
			let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
			if values?.isSymbolicLink == true { continue }
			let ext = url.pathExtension.lowercased()
			if (ext == "framework" || ext == "bundle"), values?.isDirectory == true {
				bundles.append(url)
				enumerator.skipDescendants()
			} else if (ext == "dylib" || ext == "deb"), values?.isDirectory != true {
				files.append(url)
			}
		}
		return bundles.isEmpty ? files : bundles
	}
}
