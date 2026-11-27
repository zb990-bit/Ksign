//
//  FRAppIconView.swift
//  Feather
//
//  Created by samara on 18.04.2025.
//

import SwiftUI

struct FRAppIconView: View {
	private var _app: AppInfoPresentable
	private var _size: CGFloat
	
	init(app: AppInfoPresentable, size: CGFloat = 87) {
		self._app = app
		self._size = size
	}
	
	var body: some View {
		if let uiImage = Self._image(for: _app) {
			Image(uiImage: uiImage)
				.appIconStyle(size: _size)
		} else {
			Image("App_Unknown")
				.appIconStyle(size: _size)
		}
	}

	/// 保持原逻辑：`getAppDirectory + icon` 直接读文件。
	/// 仅在无扩展名时补试 `.png`（Info.plist 常见），不再用 fileExists 拦截。
	private static func _image(for app: AppInfoPresentable) -> UIImage? {
		guard let appDir = Storage.shared.getAppDirectory(for: app) else { return nil }
		let raw = (app.icon ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
		guard !raw.isEmpty else { return nil }

		var candidates: [URL] = [appDir.appendingPathComponent(raw)]
		if (raw as NSString).pathExtension.isEmpty {
			candidates.append(appDir.appendingPathComponent("\(raw).png"))
		}

		for url in candidates {
			if let image = UIImage(contentsOfFile: url.path) {
				return image
			}
		}
		return nil
	}
}
