//
//  OptionsManager.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import Foundation
import UIKit

// MARK: - Class
class OptionsManager: ObservableObject {
	static let shared = OptionsManager()
	
	@Published var options: Options
	private let _key = "signing_options"
	
	init() {
		if let data = UserDefaults.standard.data(forKey: _key) {
			// Loading a new version must not rewrite earlier settings on decode
			// failure or force a new default on an existing user.
			self.options = (try? JSONDecoder().decode(Options.self, from: data)) ?? .defaultOptions
		} else {
			self.options = Options.defaultOptions
			_applyDefaultSigningTogglesIfNeeded()
		}
	}

	/// One-time alignment for requested default toggles (does not wipe other options).
	private func _applyDefaultSigningTogglesIfNeeded() {
		let migrationKey = "signing_options.defaults.ppq_fileshare_20261105"
		guard !UserDefaults.standard.bool(forKey: migrationKey) else { return }
		options.ppqProtection = false
		options.fileSharing = true
		options.removeURLScheme = false
		options.removeProvisioning = false
		saveOptions()
		UserDefaults.standard.set(true, forKey: migrationKey)
	}
	
	/// Saves options
	func saveOptions() {
		if let encoded = try? JSONEncoder().encode(options) {
			UserDefaults.standard.set(encoded, forKey: _key)
			objectWillChange.send()
		}
	}
	
	/// Resets options to default
	func resetToDefaults() {
		options = Options.defaultOptions
		saveOptions()
	}

	// MARK: Plugin groups

	func upsertPluginGroup(_ group: PluginInjectGroup) {
		var groups = options.effectivePluginGroups
		if let index = groups.firstIndex(where: { $0.id == group.id }) {
			groups[index] = group
		} else {
			groups.append(group)
		}
		options.effectivePluginGroups = groups
		saveOptions()
	}

	func deletePluginGroup(id: String) {
		options.effectivePluginGroups = options.effectivePluginGroups.filter { $0.id != id }
		if options.defaultPluginGroupId == id {
			options.defaultPluginGroupId = nil
		}
		if options.selectedPluginGroupId == id {
			options.selectedPluginGroupId = nil
		}
		saveOptions()
	}

	func setDefaultPluginGroup(id: String?) {
		if let id, options.pluginGroup(id: id) == nil {
			options.defaultPluginGroupId = nil
		} else {
			options.defaultPluginGroupId = id
		}
		saveOptions()
	}
}

// MARK: - Class Options
struct Options: Codable, Equatable {
	/// App name
	var appName: String?
	/// App version
	var appVersion: String?
	/// App bundle identifer
	var appIdentifier: String?
	/// App entitlements
	var appEntitlementsFile: URL?
	/// App apparence (i.e. Light/Dark/Default)
	var appAppearance: String
	/// App minimum iOS requirement (i.e. iOS 11.0)
	var minimumAppRequirement: String
	/// Random string appended to the app identifier
	var ppqString: String
	/// Basic protection against PPQ
	var ppqProtection: Bool
	/// (Better) protection against PPQ
	var dynamicProtection: Bool
	/// App identifiers list which matches and replaces
	var identifiers: [String: String]
	/// App name list which matches and replaces
	var displayNames: [String: String]
	/// Extra Info.plist key-values to add or replace when signing
	var infoPlistChanges: [String: String]?
	/// Array of files (`.dylib`, `.deb` ) to extract and inject
	var injectionFiles: [URL]
	/// Mach-o load paths to remove (i.e. `@executable_path/demo1.dylib`)
	var disInjectionFiles: [String]
	/// App files to remove from (i.e. `Frameworks/CydiaSubstrate.framework`)
	var removeFiles: [String]
	/// If app should have filesharing forcefully enabled
	var fileSharing: Bool
	/// Rewrite broken icon references that make the home-screen icon blank. nil = off.
	var fixWhiteIcon: Bool?
	/// Disable AppIcon Dark / Tintable renditions in Assets.car. nil = on.
	var fixDarkIcon: Bool?
	/// If app should have iTunes filesharing forcefully enabled
	var itunesFileSharing: Bool
	/// If app should have Pro Motion enabled (may not be needed)
	var proMotion: Bool
	/// If app should have Game Mode enabled
	var gameMode: Bool
	/// If app should use fullscreen (iPad mainly)
	var ipadFullscreen: Bool
	/// If app shouldn't have device restrictions
	var removeSupportedDevices: Bool
	/// If app shouldn't have URL Schemes
	var removeURLScheme: Bool
	/// If app should not include a `embedded.mobileprovision` (useful for JB detection)
	var removeProvisioning: Bool
	/// If app shouldn't include a "Watch Placeholder" (i.e. `Youtube Music` may include a useless app)
	var removeWatchPlaceholder: Bool
	/// Forcefully rename string files for App name
	var changeLanguageFilesForCustomDisplayName: Bool
	/// If app should be Adhoc signed instead of normally signed
	var doAdhocSigning: Bool
	/// If Ksign should remove the app after signed it in the Downloaded Apps options
    var removeApp: Bool
    /// If Ksign should only modify and no signing
    var onlyModify: Bool
	/// If Ksign copy things should start in the last used location instead of Documents dir
	var useLastExportLocation: Bool?
	/// If Ksign should use Zip or ZIPFoundation
	var extractionLibrary: String?
    /// Modifies app to support liquid glass
    var experiment_supportLiquidGlass: Bool
    /// Modifies application to use ElleKit instead of CydiaSubstrate
    var experiment_replaceSubstrateWithEllekit: Bool
    /// If Ksign should use background audio
    var backgroundAudio: Bool
    /// If Ksign should show logs when signing
    var signingLogs: Bool
    /// If Ksign should notify when download is completed
    var notifications: Bool
	/// prefix/suffix
	var prefix: String?
	var suffix: String?
	/// Also save app store downloads to the Downloads folder
	var saveAppStoreDownloadsToDownloadsFolder: Bool
	/// If tweaks should be injected into all app extensions (PlugIns and Extensions)
	var injectIntoExtensions: Bool
	/// Inject path (i.e. `@rpath`)
	var injectPath: InjectPath
	/// Inject folder (i.e. `Frameworks/`)
	var injectFolder: InjectFolder
	/// Ordered tags used to build the exported `.ipa` filename (nil = default)
	var ipaFilenameTags: [IPAFilenameTag]?
	/// Preset plugin inject groups (nil = none). File refs are Tweaks directory basenames.
	var pluginGroups: [PluginInjectGroup]?
	/// Global default group applied when opening a signing session (nil = no inject).
	var defaultPluginGroupId: String?
	/// Currently selected group for this signing session (nil = no inject).
	var selectedPluginGroupId: String?
	// default
	static let defaultOptions = Options(
		appAppearance: "Default",
		minimumAppRequirement: "Default",
		ppqString: randomString(),
		ppqProtection: false,
		dynamicProtection: false,
		identifiers: [:],
		displayNames: [:],
		infoPlistChanges: [:],
		injectionFiles: [],
		disInjectionFiles: [],
		removeFiles: [],
		fileSharing: true,
		fixWhiteIcon: false,
		fixDarkIcon: true,
		itunesFileSharing: false,
		proMotion: false,
		gameMode: false,
		ipadFullscreen: false,
		removeSupportedDevices: true,
		removeURLScheme: false,
		removeProvisioning: false,
		removeWatchPlaceholder: false,
		changeLanguageFilesForCustomDisplayName: false,
		doAdhocSigning: false,
		removeApp: false,
        onlyModify: false,
		useLastExportLocation: false,
		extractionLibrary: "Zip",
        experiment_supportLiquidGlass: false,
        experiment_replaceSubstrateWithEllekit: false,
        backgroundAudio: true,
        signingLogs: false,
        notifications: false,
        prefix: nil,
        suffix: nil,
        saveAppStoreDownloadsToDownloadsFolder: true,
		injectIntoExtensions: true,
		injectPath: .executable_path,
		injectFolder: .frameworks,
		ipaFilenameTags: IPAFilenameTag.defaultSelection,
		pluginGroups: [],
		defaultPluginGroupId: nil,
		selectedPluginGroupId: nil
	)
	
	/// White-icon repair. Missing saved values stay off.
	var isFixWhiteIconOn: Bool {
		get { fixWhiteIcon ?? false }
		set { fixWhiteIcon = newValue }
	}

	/// Dark-icon repair. Missing saved values stay on.
	var isFixDarkIconOn: Bool {
		get { fixDarkIcon ?? true }
		set { fixDarkIcon = newValue }
	}

	/// Effective ordered tags for IPA filename generation.
	var effectiveIPAFilenameTags: [IPAFilenameTag] {
		get { ipaFilenameTags ?? IPAFilenameTag.defaultSelection }
		set { ipaFilenameTags = newValue }
	}
	
	/// Effective plugin groups list.
	var effectivePluginGroups: [PluginInjectGroup] {
		get { pluginGroups ?? [] }
		set { pluginGroups = newValue }
	}
	
	func pluginGroup(id: String?) -> PluginInjectGroup? {
		guard let id, !id.isEmpty else { return nil }
		return effectivePluginGroups.first { $0.id == id }
	}
	
	/// Apply a plugin group into this signing-session options (replaces injectionFiles).
	/// Returns missing plugin file names still referenced by the group.
	@discardableResult
	mutating func applyPluginGroup(
		_ group: PluginInjectGroup?,
		tweaksDirectory: URL = FileManager.default.tweaks
	) -> [String] {
		guard let group else {
			selectedPluginGroupId = nil
			injectionFiles = []
			return []
		}
		selectedPluginGroupId = group.id
		injectPath = group.injectPath
		injectFolder = group.injectFolder
		injectIntoExtensions = group.injectIntoExtensions
		let resolved = group.resolvedPluginURLs(in: tweaksDirectory)
		injectionFiles = resolved.found
		return resolved.missing
	}
	
	/// Apply the global default group (or clear injection if none).
	@discardableResult
	mutating func applyDefaultPluginGroup(
		tweaksDirectory: URL = FileManager.default.tweaks
	) -> [String] {
		applyPluginGroup(pluginGroup(id: defaultPluginGroupId), tweaksDirectory: tweaksDirectory)
	}
	
	/// Builds an `.ipa` filename from selected tags and metadata.
	static func buildIPAFilename(
		tags: [IPAFilenameTag],
		name: String?,
		version: String?,
		bundleId: String?,
		certificate: String?,
		date: Date = Date()
	) -> String {
		IPAFilenameTag.buildFilename(
			tags: tags.isEmpty ? IPAFilenameTag.defaultSelection : tags,
			name: name,
			version: version,
			bundleId: bundleId,
			certificate: certificate,
			date: date
		)
	}
	// extraction library values
	static let extractionLibraryValues = ["Zip", "ZIPFoundation"]
	// duplicate values are not recommended!
	/// Default values for `appAppearance`
	static let appAppearanceValues = ["Default", "Light", "Dark"]
	/// Default values for `minimumAppRequirement`
	static let appMinimumAppRequirementValues = ["Default", "16.0", "15.0", "14.0", "13.0", "12.0"]
	/// Default random value for `ppqString`
	static func randomString() -> String {
		let letters = UUID().uuidString
		return String((0..<6).compactMap { _ in letters.randomElement() })
	}

	enum InjectPath: String, Codable, CaseIterable, LocalizedDescribable {
		case executable_path = "@executable_path"
		case rpath = "@rpath"
	}
	
	enum InjectFolder: String, Codable, CaseIterable, LocalizedDescribable {
		case root = "/"
		case frameworks = "/Frameworks/"
	}
	
	enum IPAFilenameTag: String, Codable, CaseIterable, Equatable {
		case name
		case version
		case bundleId
		case certificate
		case timestamp
		
		static let defaultSelection: [IPAFilenameTag] = [.name, .version, .bundleId]
		
		var localizationKey: String {
			switch self {
			case .name: return "IPA Filename Name"
			case .version: return "IPA Filename Version"
			case .bundleId: return "BundleId"
			case .certificate: return "Certificate"
			case .timestamp: return "Timestamp"
			}
		}
		
		static func buildFilename(
			tags: [IPAFilenameTag],
			name: String?,
			version: String?,
			bundleId: String?,
			certificate: String?,
			date: Date = Date()
		) -> String {
			let selected = Set(tags)
			var nameVersion: [String] = []
			if selected.contains(.name) {
				nameVersion.append(sanitizeComponent(name ?? "App"))
			}
			if selected.contains(.version) {
				nameVersion.append(sanitizeComponent(version ?? "0"))
			}
			
			var result = nameVersion.joined(separator: "_")
			
			if selected.contains(.bundleId) {
				let id = sanitizeComponent(bundleId ?? "bundle")
				result = result.isEmpty ? id : "\(result)@\(id)"
			}
			if selected.contains(.certificate) {
				let cert = sanitizeComponent(certificate ?? "Certificate")
				result = result.isEmpty ? cert : "\(result)_\(cert)"
			}
			if selected.contains(.timestamp) {
				let ts = String(Int(date.timeIntervalSince1970))
				result = result.isEmpty ? ts : "\(result)_\(ts)"
			}
			
			if result.isEmpty {
				result = "App"
			}
			return result + ".ipa"
		}
		
		static func previewExample(tags: [IPAFilenameTag]) -> String {
			buildFilename(
				tags: tags,
				name: "AppDemo",
				version: "1.0",
				bundleId: "x.xx.xxx",
				certificate: "Cert",
				date: Date(timeIntervalSince1970: 1700000000)
			)
		}
		
		private static func sanitizeComponent(_ value: String) -> String {
			let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
			let cleaned = value
				.components(separatedBy: invalid)
				.joined()
				.trimmingCharacters(in: .whitespacesAndNewlines)
			return cleaned.isEmpty ? "App" : cleaned
		}
	}
}

// MARK: - Plugin Inject Group

/// A reusable preset of plugins + inject parameters for signing.
/// `pluginFileNames` are basenames under the Tweaks directory (not absolute URLs).
struct PluginInjectGroup: Codable, Equatable, Identifiable, Hashable {
	var id: String
	var name: String
	var pluginFileNames: [String]
	var injectPath: Options.InjectPath
	var injectFolder: Options.InjectFolder
	var injectIntoExtensions: Bool

	static func make(
		name: String,
		injectPath: Options.InjectPath = .executable_path,
		injectFolder: Options.InjectFolder = .frameworks,
		injectIntoExtensions: Bool = true
	) -> PluginInjectGroup {
		PluginInjectGroup(
			id: UUID().uuidString,
			name: name,
			pluginFileNames: [],
			injectPath: injectPath,
			injectFolder: injectFolder,
			injectIntoExtensions: injectIntoExtensions
		)
	}

	/// Resolve Tweaks-directory filenames to real URLs; report missing names separately.
	func resolvedPluginURLs(
		in tweaksDirectory: URL = FileManager.default.tweaks
	) -> (found: [URL], missing: [String]) {
		var found: [URL] = []
		var missing: [String] = []
		var seen = Set<String>()
		for rawName in pluginFileNames {
			let name = (rawName as NSString).lastPathComponent
			guard !name.isEmpty, seen.insert(name).inserted else { continue }
			let url = tweaksDirectory.appendingPathComponent(name)
			if FileManager.default.fileExists(atPath: url.path) {
				found.append(url)
			} else {
				missing.append(name)
			}
		}
		return (found, missing)
	}

	mutating func setPluginFileNames(from urls: [URL]) {
		var names: [String] = []
		var seen = Set<String>()
		for url in urls {
			let name = url.lastPathComponent
			guard !name.isEmpty, seen.insert(name).inserted else { continue }
			names.append(name)
		}
		pluginFileNames = names
	}
}

protocol LocalizedDescribable {
	var localizedDescription: String { get }
}

extension LocalizedDescribable where Self: RawRepresentable, RawValue == String {
	var localizedDescription: String {
		let localized = NSLocalizedString(self.rawValue, comment: "")
		return localized == self.rawValue ? self.rawValue : localized
	}
}
