//
//  LaunchSplashView.swift
//  Ksign
//
//  启动瞬间显示当前 App Icon（跟随签名工具改图标），系统 Launch Screen 无法绑定 AppIcon。
//

import SwiftUI

struct LaunchSplashView: View {
	var body: some View {
		ZStack {
			Color(uiColor: .systemBackground)
				.ignoresSafeArea()
			Image(uiImage: AppIconImage.current())
				.resizable()
				.scaledToFit()
				.frame(width: 120, height: 120)
				.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
		}
	}
}
