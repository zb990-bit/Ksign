//
//  FRIconCellView.swift
//  NimbleKit
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import NukeUI
import NimbleViews

// MARK: - View
struct FRIconCellView: View {
	var title: String
	var subtitle: String
	var iconUrl: URL?
	/// 主图标加载失败 / 缺失时回退（软件源后台配置图标）
	var fallbackIconUrl: URL?
	var trailing: AnyView?
	
	init(
		title: String,
		subtitle: String,
		iconUrl: URL?,
		fallbackIconUrl: URL? = nil,
		trailing: AnyView? = nil
	) {
		self.title = title
		self.subtitle = subtitle
		self.iconUrl = iconUrl
		self.fallbackIconUrl = fallbackIconUrl
		self.trailing = trailing
	}
	
	// MARK: Body
	var body: some View {
		HStack(spacing: 9) {
			_icon
			NBTitleWithSubtitleView(
				title: title,
				subtitle: subtitle,
				linelimit: 0
			)
			
			if let trailing = trailing {
				Spacer()
				trailing
			}
		}
	}

	@ViewBuilder
	private var _icon: some View {
		if let iconURL = iconUrl {
			LazyImage(url: iconURL) { state in
				if let image = state.image {
					image.appIconStyle()
				} else if state.error != nil {
					_fallbackOrPlaceholder
				} else {
					// loading
					standardIcon
						.opacity(0.35)
						.overlay { ProgressView().scaleEffect(0.7) }
				}
			}
		} else {
			_fallbackOrPlaceholder
		}
	}

	@ViewBuilder
	private var _fallbackOrPlaceholder: some View {
		if let fallback = fallbackIconUrl {
			LazyImage(url: fallback) { state in
				if let image = state.image {
					image.appIconStyle()
				} else {
					standardIcon
				}
			}
		} else {
			standardIcon
		}
	}
	
	var standardIcon: some View {
		Image("App_Unknown")
			.appIconStyle()
	}
}
