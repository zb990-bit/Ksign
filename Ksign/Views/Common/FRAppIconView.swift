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
		Group {
			if
				let iconFilePath = Storage.shared.getAppDirectory(for: _app)?.appendingPathComponent(_app.icon ?? ""),
				let uiImage = UIImage(contentsOfFile: iconFilePath.path)
			{
				Image(uiImage: uiImage)
					.appIconStyle(size: _size)
			} else {
				Image("App_Unknown")
					.appIconStyle(size: _size)
			}
		}
		// 强制按 app 身份刷新，避免并发导入时 SwiftUI 复用错图标
		.id(_app.uuid ?? _app.identifier ?? "unknown")
	}
}
