//
//  AppIconRepair.swift
//  Feather
//

import Foundation
import OSLog

/// Repairs blank home-screen icons and disables AppIcon Dark / Tintable renditions.
enum AppIconRepair {
	static func fixWhiteIcon(in app: URL) {
		let plistURL = app.appendingPathComponent("Info.plist")
		guard
			let raw = NSDictionary(contentsOf: plistURL),
			let info = raw.mutableCopy() as? NSMutableDictionary
		else {
			print("Fix white icon: Info.plist missing, skipped")
			return
		}

		let references = _iconReferences(in: info)
		if !references.isEmpty, references.allSatisfy({ _iconReferenceExists($0, in: app) }) {
			print("Fix white icon: CFBundleIconFiles already points to existing files, skipping rewrite")
			return
		}

		let candidates = _usableIconFiles(in: app)
		guard !candidates.isEmpty else {
			print("Fix white icon: no usable icon file found")
			return
		}

		let phoneNames = _uniqueStems(candidates.filter { !$0.localizedCaseInsensitiveContains("~ipad") })
		let padNames = _uniqueStems(candidates.filter { $0.localizedCaseInsensitiveContains("~ipad") })
		let primaryNames = phoneNames.isEmpty ? _uniqueStems(candidates) : phoneNames
		guard let loggedName = candidates.first else { return }

		info["CFBundleIconFiles"] = primaryNames
		_writePrimaryIconFiles(primaryNames, key: "CFBundleIcons", in: info)
		let ipadNames = padNames.isEmpty ? primaryNames : _merged(primaryNames, padNames)
		_writePrimaryIconFiles(ipadNames, key: "CFBundleIcons~ipad", in: info)

		do {
			try info.write(to: plistURL)
			print("Fixed blank icon: \(loggedName)")
			Logger.signing.info("Fixed blank icon: \(loggedName, privacy: .public)")
		} catch {
			print("Fix white icon: failed to write Info.plist")
		}
	}

	static func fixDarkIcon(in app: URL) {
		let carURL = app.appendingPathComponent("Assets.car")
		guard FileManager.default.fileExists(atPath: carURL.path) else {
			print("Fix dark icon: Assets.car does not exist, skipped")
			return
		}

		guard var data = try? Data(contentsOf: carURL) else {
			print("Fix dark icon: Assets.car unreadable, skipped")
			return
		}

		guard let catalog = AssetCatalog(data: data) else {
			print("Fix dark icon: Assets.car parse failed, skipped")
			return
		}

		guard let appIconID = catalog.appIconIdentifier() else {
			print("Fix dark icon: no AppIcon Dark/Tintable rendition in package, skipped")
			return
		}

		let darkAppearances = catalog.appearanceValues(
			named: ["UIAppearanceDark", "NSAppearanceNameDarkAqua"],
			fallback: 1
		)
		let tintAppearances = catalog.appearanceValues(
			named: ["ISAppearanceTintable"],
			fallback: 10
		)

		var darkCount = 0
		var tintCount = 0
		for rendition in catalog.renditions() {
			guard rendition.identifier == appIconID else { continue }
			let kind: RenditionKind
			if let appearance = rendition.appearance {
				if darkAppearances.contains(appearance) {
					kind = .dark
				} else if tintAppearances.contains(appearance) {
					kind = .tintable
				} else {
					continue
				}
			} else if rendition.name.localizedCaseInsensitiveContains("Dark") {
				kind = .dark
			} else if rendition.name.localizedCaseInsensitiveContains("Tint") {
				kind = .tintable
			} else {
				continue
			}

			guard rendition.identifierOffset + 1 < data.count else { continue }
			data[rendition.identifierOffset] = 0xFF
			data[rendition.identifierOffset + 1] = 0xFF
			switch kind {
			case .dark: darkCount += 1
			case .tintable: tintCount += 1
			}
		}

		let total = darkCount + tintCount
		guard total > 0 else {
			print("Fix dark icon: no AppIcon Dark/Tintable rendition in package, skipped")
			return
		}

		do {
			try data.write(to: carURL, options: .atomic)
			print("Dark icon fix: disabled \(total) AppIcon key(s) (Dark \(darkCount) + Tintable \(tintCount))")
			Logger.signing.info("Dark icon fix: disabled \(total) AppIcon key(s) (Dark \(darkCount) + Tintable \(tintCount))")
		} catch {
			print("Fix dark icon: failed to write Assets.car")
		}
	}

	private enum RenditionKind {
		case dark
		case tintable
	}

	private static func _iconReferences(in info: NSDictionary) -> [String] {
		var names: [String] = []
		if let files = info["CFBundleIconFiles"] as? [String] {
			names.append(contentsOf: files)
		}
		if let file = info["CFBundleIconFile"] as? String, !file.isEmpty {
			names.append(file)
		}
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			guard
				let icons = info[key] as? [String: Any],
				let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
				let files = primary["CFBundleIconFiles"] as? [String]
			else {
				continue
			}
			names.append(contentsOf: files)
		}
		return names
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
	}

	private static func _iconReferenceExists(_ name: String, in app: URL) -> Bool {
		let base = name.lowercased().hasSuffix(".png") ? String(name.dropLast(4)) : name
		let candidates = [
			name,
			base,
			"\(base).png",
			"\(base)@2x.png",
			"\(base)@3x.png",
			"\(base)~iphone.png",
			"\(base)@2x~iphone.png",
			"\(base)@3x~iphone.png",
			"\(base)~ipad.png",
			"\(base)@2x~ipad.png",
			"\(base)@3x~ipad.png"
		]
		return candidates.contains {
			FileManager.default.fileExists(atPath: app.appendingPathComponent($0).path)
		}
	}

	private static func _usableIconFiles(in app: URL) -> [String] {
		let files = (try? FileManager.default.contentsOfDirectory(atPath: app.path)) ?? []
		let matched = files.filter { file in
			guard file.lowercased().hasSuffix(".png") else { return false }
			return file.hasPrefix("AppIcon")
				|| file.hasPrefix("Icon@")
				|| file.hasPrefix("Icon~")
				|| file == "Icon.png"
				|| file.hasPrefix("Icon.")
		}
		return matched.sorted { lhs, rhs in
			let leftApp = lhs.hasPrefix("AppIcon")
			let rightApp = rhs.hasPrefix("AppIcon")
			if leftApp != rightApp { return leftApp && !rightApp }
			return lhs < rhs
		}
	}

	private static func _uniqueStems(_ files: [String]) -> [String] {
		var names: [String] = []
		var seen = Set<String>()
		for file in files {
			let stem = _iconStem(file)
			guard !stem.isEmpty, seen.insert(stem).inserted else { continue }
			names.append(stem)
		}
		return names
	}

	private static func _iconStem(_ file: String) -> String {
		var stem = file
		if stem.lowercased().hasSuffix(".png") {
			stem = String(stem.dropLast(4))
		}
		for token in ["@3x", "@2x", "~ipad", "~iphone"] {
			stem = stem.replacingOccurrences(of: token, with: "")
		}
		return stem
	}

	private static func _merged(_ first: [String], _ second: [String]) -> [String] {
		var names = first
		var seen = Set(first)
		for name in second where seen.insert(name).inserted {
			names.append(name)
		}
		return names
	}

	private static func _writePrimaryIconFiles(_ names: [String], key: String, in info: NSMutableDictionary) {
		guard !names.isEmpty else { return }
		var icons = (info[key] as? [String: Any]) ?? [:]
		var primary = (icons["CFBundlePrimaryIcon"] as? [String: Any]) ?? [:]
		primary["CFBundleIconFiles"] = names
		icons["CFBundlePrimaryIcon"] = primary
		info[key] = icons
	}
}

// MARK: - Assets.car

private struct AssetCatalog {
	struct Rendition {
		var identifier: UInt16
		var appearance: UInt16?
		var name: String
		var identifierOffset: Int
	}

	private let data: Data
	private let blocks: [(offset: Int, length: Int)]
	private let variables: [String: Int]
	private let attributes: [UInt32]

	init?(data: Data) {
		guard data.count >= 32, data.starts(with: Data("BOMStore".utf8)) else { return nil }
		let blockCount = Int(Self._u32be(data, 12))
		let indexOffset = Int(Self._u32be(data, 16))
		let varsOffset = Int(Self._u32be(data, 24))
		guard blockCount > 0, indexOffset >= 0, varsOffset >= 0 else { return nil }

		var blocks: [(offset: Int, length: Int)] = []
		blocks.reserveCapacity(blockCount)
		var cursor = indexOffset + 4
		for _ in 0..<blockCount {
			guard cursor + 8 <= data.count else { return nil }
			let offset = Int(Self._u32be(data, cursor))
			let length = Int(Self._u32be(data, cursor + 4))
			guard offset >= 0, length >= 0, offset + length <= data.count else { return nil }
			blocks.append((offset, length))
			cursor += 8
		}

		guard varsOffset + 4 <= data.count else { return nil }
		let varCount = Int(Self._u32be(data, varsOffset))
		var variables: [String: Int] = [:]
		cursor = varsOffset + 4
		for _ in 0..<varCount {
			guard cursor + 5 <= data.count else { return nil }
			let blockIndex = Int(Self._u32be(data, cursor))
			let nameLength = Int(data[cursor + 4])
			cursor += 5
			guard cursor + nameLength <= data.count, blockIndex < blocks.count else { return nil }
			let nameData = data.subdata(in: cursor..<(cursor + nameLength))
			guard let name = String(data: nameData, encoding: .ascii) else { return nil }
			variables[name] = blockIndex
			cursor += nameLength
		}

		guard
			let keyFormatIndex = variables["KEYFORMAT"],
			let keyFormat = Self._block(data, blocks, keyFormatIndex),
			keyFormat.count >= 12
		else {
			return nil
		}
		let magic = String(data: keyFormat.prefix(4), encoding: .ascii)
		guard magic == "tmfk" || magic == "kfmt" else { return nil }
		let attributeCount = Int(Self._u32le(keyFormat, 8))
		guard attributeCount > 0, keyFormat.count >= 12 + attributeCount * 4 else { return nil }
		var attributes: [UInt32] = []
		for index in 0..<attributeCount {
			attributes.append(Self._u32le(keyFormat, 12 + index * 4))
		}
		guard attributes.contains(17) else { return nil }

		self.data = data
		self.blocks = blocks
		self.variables = variables
		self.attributes = attributes
	}

	func appIconIdentifier() -> UInt16? {
		guard let facetIndex = variables["FACETKEYS"] else { return nil }
		for entry in _treeEntries(facetIndex) {
			guard
				let key = Self._block(data, blocks, entry.key),
				let value = Self._block(data, blocks, entry.value)
			else {
				continue
			}
			let name = String(data: key.prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
			guard name == "AppIcon" else { continue }
			guard value.count >= 6 else { continue }
			let pairCount = Int(Self._u16le(value, 4))
			var cursor = 6
			for _ in 0..<pairCount {
				guard cursor + 4 <= value.count else { break }
				let attribute = Self._u16le(value, cursor)
				let attributeValue = Self._u16le(value, cursor + 2)
				if attribute == 17 {
					return attributeValue
				}
				cursor += 4
			}
		}
		return nil
	}

	func appearanceValues(named names: [String], fallback: UInt16) -> Set<UInt16> {
		var values: Set<UInt16> = [fallback]
		guard let appearanceIndex = variables["APPEARANCEKEYS"] else { return values }
		for entry in _treeEntries(appearanceIndex) {
			guard
				let key = Self._block(data, blocks, entry.key),
				let value = Self._block(data, blocks, entry.value),
				value.count >= 2
			else {
				continue
			}
			let name = String(data: key.prefix(while: { $0 != 0 }), encoding: .utf8) ?? ""
			if names.contains(name) {
				values.insert(Self._u16le(value, 0))
			}
		}
		return values
	}

	func renditions() -> [Rendition] {
		guard
			let renditionIndex = variables["RENDITIONS"],
			let identifierIndex = attributes.firstIndex(of: 17)
		else {
			return []
		}
		let appearanceIndex = attributes.firstIndex(of: 7)
		let keyLength = attributes.count * 2
		var result: [Rendition] = []
		for entry in _treeEntries(renditionIndex) {
			guard
				entry.key < blocks.count,
				let key = Self._block(data, blocks, entry.key),
				key.count >= keyLength
			else {
				continue
			}
			let identifier = Self._u16le(key, identifierIndex * 2)
			let appearance = appearanceIndex.map { Self._u16le(key, $0 * 2) }
			let value = Self._block(data, blocks, entry.value) ?? Data()
			result.append(
				Rendition(
					identifier: identifier,
					appearance: appearance,
					name: Self._csiName(value),
					identifierOffset: blocks[entry.key].offset + identifierIndex * 2
				)
			)
		}
		return result
	}

	private func _treeEntries(_ treeBlock: Int) -> [(key: Int, value: Int)] {
		guard
			let tree = Self._block(data, blocks, treeBlock),
			tree.count >= 12,
			tree.starts(with: Data("tree".utf8))
		else {
			return []
		}
		let root = Int(Self._u32be(tree, 8))
		var entries: [(key: Int, value: Int)] = []
		var seen = Set<Int>()
		_walk(node: root, seen: &seen, entries: &entries)
		return entries
	}

	private func _walk(node: Int, seen: inout Set<Int>, entries: inout [(key: Int, value: Int)]) {
		guard node < blocks.count, seen.insert(node).inserted else { return }
		guard let raw = Self._block(data, blocks, node), raw.count >= 12 else { return }
		let isLeaf = Self._u16be(raw, 0)
		let count = Int(Self._u16be(raw, 2))
		let forward = Int(Self._u32be(raw, 4))
		var cursor = 12
		if isLeaf == 1 {
			for _ in 0..<count {
				guard cursor + 8 <= raw.count else { break }
				let value = Int(Self._u32be(raw, cursor))
				let key = Int(Self._u32be(raw, cursor + 4))
				entries.append((key, value))
				cursor += 8
			}
			if forward != 0 {
				_walk(node: forward, seen: &seen, entries: &entries)
			}
		} else {
			var children: [Int] = []
			for _ in 0..<count {
				guard cursor + 8 <= raw.count else { break }
				children.append(Int(Self._u32be(raw, cursor)))
				cursor += 8
			}
			if cursor + 4 <= raw.count {
				children.append(Int(Self._u32be(raw, cursor)))
			}
			for child in children {
				_walk(node: child, seen: &seen, entries: &entries)
			}
		}
	}

	private static func _block(_ data: Data, _ blocks: [(offset: Int, length: Int)], _ index: Int) -> Data? {
		guard index >= 0, index < blocks.count else { return nil }
		let block = blocks[index]
		guard block.length > 0, block.offset + block.length <= data.count else { return nil }
		return data.subdata(in: block.offset..<(block.offset + block.length))
	}

	private static func _csiName(_ value: Data) -> String {
		guard let range = value.range(of: Data("AppIcon".utf8)) ?? value.range(of: Data(".png".utf8)) else {
			return ""
		}
		let start = range.lowerBound
		var end = start
		while end < value.count, value[end] >= 32, value[end] < 127 {
			end += 1
		}
		return String(data: value.subdata(in: start..<end), encoding: .ascii) ?? ""
	}

	private static func _u16be(_ data: Data, _ offset: Int) -> UInt16 {
		UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
	}

	private static func _u32be(_ data: Data, _ offset: Int) -> UInt32 {
		(UInt32(data[offset]) << 24)
			| (UInt32(data[offset + 1]) << 16)
			| (UInt32(data[offset + 2]) << 8)
			| UInt32(data[offset + 3])
	}

	private static func _u16le(_ data: Data, _ offset: Int) -> UInt16 {
		UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
	}

	private static func _u32le(_ data: Data, _ offset: Int) -> UInt32 {
		UInt32(data[offset])
			| UInt32(data[offset + 1]) << 8
			| UInt32(data[offset + 2]) << 16
			| UInt32(data[offset + 3]) << 24
	}
}
