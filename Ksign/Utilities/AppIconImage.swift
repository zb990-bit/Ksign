//
//  AppIconImage.swift
//  Ksign
//
//  读取当前主屏幕图标（含备用图标 / 签名工具替换后的图标文件）。
//

import UIKit

enum AppIconImage {
	/// 当前生效的 App Icon；优先备用图标，再 Info.plist / 包内图标文件。
	static func current() -> UIImage {
		if let alt = UIApplication.shared.alternateIconName,
		   let image = UIImage(named: alt) {
			return image
		}
		return primary()
	}

	/// 主图标本身，不跟随备用图标。
	static func primary() -> UIImage {
		if let name = Bundle.main.iconFileName {
			if let image = UIImage(named: name) {
				return image
			}
			if let image = _loadBundlePNG(named: name) {
				return image
			}
		}

		// 签名工具常直接替换 Payload 里的 AppIcon*.png
		for candidate in _commonIconBasenames {
			if let image = UIImage(named: candidate) ?? _loadBundlePNG(named: candidate) {
				return image
			}
		}

		return UIImage(named: "LaunchAppIcon")
			?? UIImage(named: "App_Unknown")
			?? UIImage()
	}

	private static let _commonIconBasenames = [
		"AppIcon60x60@2x",
		"AppIcon60x60@3x",
		"AppIcon76x76@2x~ipad",
		"AppIcon",
		"Icon",
		"icon",
	]

	private static func _loadBundlePNG(named name: String) -> UIImage? {
		let base = (name as NSString).deletingPathExtension
		let candidates: [String?] = [
			Bundle.main.path(forResource: name, ofType: nil),
			Bundle.main.path(forResource: base, ofType: "png"),
			Bundle.main.path(forResource: "\(base)@2x", ofType: "png"),
			Bundle.main.path(forResource: "\(base)@3x", ofType: "png"),
		]
		for path in candidates {
			guard let path, let image = UIImage(contentsOfFile: path) else { continue }
			return image
		}
		return nil
	}
}
