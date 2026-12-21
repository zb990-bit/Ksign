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
			HStack(alignment: .center, spacing: 8) {
				Text(_title)
					.font(.subheadline)
					.lineLimit(1)
				Spacer(minLength: 8)
				if let enabled = _boolValue(value) {
					_statusIcon(enabled: enabled)
				} else {
					Text(_formatted(value))
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.minimumScaleFactor(0.75)
						.multilineTextAlignment(.trailing)
				}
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

	private func _boolValue(_ value: Any) -> Bool? {
		if let bool = value as? Bool { return bool }
		if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
			return number.boolValue
		}
		return nil
	}

	private func _statusIcon(enabled: Bool) -> some View {
		ZStack {
			Circle()
				.fill(enabled ? Color.green : Color(.systemGray3))
			Image(systemName: enabled ? "checkmark" : "xmark")
				.font(.system(size: 9, weight: .bold))
				.foregroundStyle(.white)
		}
		.frame(width: 18, height: 18)
		.accessibilityLabel(enabled ? "已开启" : "未开启")
	}
}
