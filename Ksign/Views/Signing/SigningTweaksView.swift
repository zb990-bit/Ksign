//
//  SigningTweaksView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI

// MARK: - View
/// Session/temporary tweak picker — wraps shared editor, syncing Options.injectionFiles ↔ basenames.
struct SigningTweaksView: View {
	@Binding var options: Options

	@State private var _selectedFileNames: [String] = []

	var body: some View {
		PluginInjectionEditorView(
			injectPath: $options.injectPath,
			injectFolder: $options.injectFolder,
			injectIntoExtensions: $options.injectIntoExtensions,
			selectedFileNames: $_selectedFileNames,
			navigationTitle: .localized("Tweaks")
		)
		.onAppear {
			_selectedFileNames = options.injectionFiles.map(\.lastPathComponent)
		}
		.onChange(of: _selectedFileNames) { names in
			let dir = FileManager.default.tweaks
			options.injectionFiles = names.map { dir.appendingPathComponent($0) }
		}
	}
}
