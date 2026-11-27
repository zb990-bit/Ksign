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
	private var _identity: String
	
	init(app: AppInfoPresentable, size: CGFloat = 87) {
		self._app = app
		self._size = size
		let dir = Storage.shared.getAppDirectory(for: app)?.path ?? ""
		self._identity = "\(app.uuid ?? "")|\(app.icon ?? "")|\(dir)|\(app.name ?? "")"
	}
	
	var body: some View {
		Group {
			if
				let iconFilePath = Storage.shared.getAppDirectory(for: _app)?.appendingPathComponent(_app.icon ?? ""),
				FileManager.default.fileExists(atPath: iconFilePath.path),
				let uiImage = UIImage(contentsOfFile: iconFilePath.path)
			{
				Image(uiImage: uiImage)
					.appIconStyle(size: _size)
			} else {
				Image("App_Unknown")
					.appIconStyle(size: _size)
			}
		}
		// iOS 16 List 行复用时必须用完整身份，否则会串图标
		.id(_identity)
	}
}
