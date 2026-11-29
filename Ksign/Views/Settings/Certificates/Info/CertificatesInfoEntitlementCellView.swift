//
//  CertificatesInfoEntitlementCellView.swift
//  Feather
//
//  Created by samara on 27.04.2025.
//

import SwiftUI

// MARK: - View
struct CertificatesInfoEntitlementCellView: View {
	let key: String
	let value: Any
	@State private var _isExpanded = false
	
	private var _title: String { EntitlementChineseTitle.title(for: key) }
	
	// MARK: Body
	var body: some View {
		if let dict = value as? [String: Any] {
			_makeDisclosureGroup(items: dict.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 })
		} else if let array = value as? [Any] {
			_makeDisclosureGroup(items: array.enumerated().map { ("\($0)", $1) })
		} else {
			HStack(alignment: .firstTextBaseline, spacing: 8) {
				Text(_title)
					.font(.subheadline)
					.lineLimit(1)
				Spacer(minLength: 8)
				Text(_formatted(value))
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.minimumScaleFactor(0.75)
					.multilineTextAlignment(.trailing)
			}
			.padding(.vertical, 1)
		}
	}
	
	private func _makeDisclosureGroup(items: [(String, Any)]) -> some View {
		DisclosureGroup(isExpanded: $_isExpanded) {
			ForEach(items, id: \.0) { item in
				CertificatesInfoEntitlementCellView(key: item.0, value: item.1)
			}
		} label: {
			HStack {
				Text(_title)
					.font(.subheadline)
					.lineLimit(1)
				Spacer()
				Text(_summary(for: value))
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		}
	}
	
	private func _summary(for value: Any) -> String {
		if let dict = value as? [String: Any] {
			return "\(dict.count)"
		}
		if let array = value as? [Any] {
			if array.count == 1, let only = array.first {
				return _formatted(only)
			}
			return "\(array.count)"
		}
		return _formatted(value)
	}
	
	private func _formatted(_ value: Any) -> String {
		switch value {
		case let bool as Bool: return bool ? "✓" : "✗"
		case let number as NSNumber: return number.stringValue
		case let string as String: return string
		default: return String(describing: value)
		}
	}
}
