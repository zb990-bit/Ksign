//
//  DeviceModelInfo.swift
//  Ksign
//
//  读取 utsname.machine，映射为具体营销型号（避免 UIDevice.model 只显示「iPhone」）。
//

import Foundation
import UIKit

enum DeviceModelInfo {
	/// 硬件标识，如 iPhone16,2
	static var machineIdentifier: String {
		var info = utsname()
		uname(&info)
		return withUnsafePointer(to: &info.machine) { ptr in
			ptr.withMemoryRebound(to: CChar.self, capacity: 1) {
				String(cString: $0)
			}
		}
	}

	/// 后台「型号」列展示用：优先营销名，未知则回退硬件标识
	static var displayName: String {
		let machine = machineIdentifier
		if let name = marketingNames[machine] {
			return name
		}
		if machine.hasPrefix("iPhone") || machine.hasPrefix("iPad") || machine.hasPrefix("iPod") {
			return machine
		}
		#if targetEnvironment(simulator)
		return "Simulator (\(UIDevice.current.model))"
		#else
		return UIDevice.current.model
		#endif
	}

	private static let marketingNames: [String: String] = [
		// iPhone 18 / Duo 系列
		"iPhone19,2": "iPhone 18 Pro",
		"iPhone19,3": "iPhone 18 Pro Max",
		"iPhone19,7": "iPhone 18 Pro Max",
		"iPhone19,4": "iPhone Duo",
		// iPhone 17 系列
		"iPhone18,1": "iPhone 17 Pro",
		"iPhone18,2": "iPhone 17 Pro Max",
		"iPhone18,3": "iPhone 17",
		"iPhone18,4": "iPhone Air",
		"iPhone18,5": "iPhone 17e",
		// iPhone 16 系列
		"iPhone17,1": "iPhone 16 Pro",
		"iPhone17,2": "iPhone 16 Pro Max",
		"iPhone17,3": "iPhone 16",
		"iPhone17,4": "iPhone 16 Plus",
		"iPhone17,5": "iPhone 16e",
		// iPhone 15 系列
		"iPhone16,1": "iPhone 15 Pro",
		"iPhone16,2": "iPhone 15 Pro Max",
		"iPhone15,4": "iPhone 15",
		"iPhone15,5": "iPhone 15 Plus",
		// iPhone 14 系列
		"iPhone14,7": "iPhone 14",
		"iPhone14,8": "iPhone 14 Plus",
		"iPhone15,2": "iPhone 14 Pro",
		"iPhone15,3": "iPhone 14 Pro Max",
		// iPhone 13 系列
		"iPhone14,5": "iPhone 13",
		"iPhone14,4": "iPhone 13 mini",
		"iPhone14,2": "iPhone 13 Pro",
		"iPhone14,3": "iPhone 13 Pro Max",
		// iPhone 12 系列
		"iPhone13,2": "iPhone 12",
		"iPhone13,1": "iPhone 12 mini",
		"iPhone13,3": "iPhone 12 Pro",
		"iPhone13,4": "iPhone 12 Pro Max",
		// iPhone 11 / SE / X 系列
		"iPhone12,1": "iPhone 11",
		"iPhone12,3": "iPhone 11 Pro",
		"iPhone12,5": "iPhone 11 Pro Max",
		"iPhone12,8": "iPhone SE (2nd generation)",
		"iPhone14,6": "iPhone SE (3rd generation)",
		"iPhone10,1": "iPhone 8",
		"iPhone10,4": "iPhone 8",
		"iPhone10,2": "iPhone 8 Plus",
		"iPhone10,5": "iPhone 8 Plus",
		"iPhone10,3": "iPhone X",
		"iPhone10,6": "iPhone X",
		"iPhone11,2": "iPhone XS",
		"iPhone11,4": "iPhone XS Max",
		"iPhone11,6": "iPhone XS Max",
		"iPhone11,8": "iPhone XR",
		"iPhone9,1": "iPhone 7",
		"iPhone9,3": "iPhone 7",
		"iPhone9,2": "iPhone 7 Plus",
		"iPhone9,4": "iPhone 7 Plus",
		"iPhone8,1": "iPhone 6s",
		"iPhone8,2": "iPhone 6s Plus",
		"iPhone8,4": "iPhone SE (1st generation)",
		// 常见 iPad
		"iPad13,1": "iPad Air (4th generation)",
		"iPad13,2": "iPad Air (4th generation)",
		"iPad13,16": "iPad Air (5th generation)",
		"iPad13,17": "iPad Air (5th generation)",
		"iPad14,8": "iPad Air (6th generation)",
		"iPad14,9": "iPad Air (6th generation)",
		"iPad14,10": "iPad Air (6th generation)",
		"iPad14,11": "iPad Air (6th generation)",
		"iPad13,4": "iPad Pro 11-inch (3rd generation)",
		"iPad13,5": "iPad Pro 11-inch (3rd generation)",
		"iPad13,6": "iPad Pro 11-inch (3rd generation)",
		"iPad13,7": "iPad Pro 11-inch (3rd generation)",
		"iPad13,8": "iPad Pro 12.9-inch (5th generation)",
		"iPad13,9": "iPad Pro 12.9-inch (5th generation)",
		"iPad13,10": "iPad Pro 12.9-inch (5th generation)",
		"iPad13,11": "iPad Pro 12.9-inch (5th generation)",
		"iPad14,3": "iPad Pro 11-inch (4th generation)",
		"iPad14,4": "iPad Pro 11-inch (4th generation)",
		"iPad14,5": "iPad Pro 12.9-inch (6th generation)",
		"iPad14,6": "iPad Pro 12.9-inch (6th generation)",
		"iPad16,3": "iPad Pro 11-inch (M4)",
		"iPad16,4": "iPad Pro 11-inch (M4)",
		"iPad16,5": "iPad Pro 13-inch (M4)",
		"iPad16,6": "iPad Pro 13-inch (M4)",
		"iPad12,1": "iPad (9th generation)",
		"iPad12,2": "iPad (9th generation)",
		"iPad13,18": "iPad (10th generation)",
		"iPad13,19": "iPad (10th generation)",
		"iPad14,1": "iPad mini (6th generation)",
		"iPad14,2": "iPad mini (6th generation)",
	]
}
