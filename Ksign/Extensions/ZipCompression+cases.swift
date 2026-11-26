//
//  ZipCompression+cases.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import Zip
import NimbleExtensions

extension ZipCompression {
	static var allCases: [ZipCompression] {
		return [.NoCompression, .BestSpeed, .DefaultCompression, .BestCompression]
	}
	
	var label: String {
		switch self {
		case .NoCompression: return String.localized("None")
		case .BestSpeed: return String.localized("Speed")
		case .DefaultCompression: return String.localized("Default")
		case .BestCompression: return String.localized("Best")
		}
	}
}
