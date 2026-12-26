//
//  FRIconCellView.swift
//  NimbleKit
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import Nuke
import NukeUI
import NimbleViews

// MARK: - View
struct FRIconCellView: View {
	var title: String
	var subtitle: String
	/// 标准列表第三行介绍；有值时按三行排，高度不超过图标。
	var detail: String?
	var iconUrl: URL?
	/// 主图标加载失败 / 缺失时回退（软件源后台配置图标）
	var fallbackIconUrl: URL?
	var trailing: AnyView?
	
	init(
		title: String,
		subtitle: String,
		detail: String? = nil,
		iconUrl: URL?,
		fallbackIconUrl: URL? = nil,
		trailing: AnyView? = nil
	) {
		self.title = title
		self.subtitle = subtitle
		self.detail = detail
		self.iconUrl = iconUrl
		self.fallbackIconUrl = fallbackIconUrl
		self.trailing = trailing
	}
	
	// MARK: Body
	var body: some View {
		HStack(spacing: 9) {
			_icon
			if let detail {
				_threeLineText(detail: detail)
			} else {
				NBTitleWithSubtitleView(
					title: title,
					subtitle: subtitle,
					linelimit: 0
				)
			}
			
			if let trailing = trailing {
				Spacer()
				trailing
			}
		}
	}

	private func _threeLineText(detail: String) -> some View {
		VStack(alignment: .leading, spacing: 0) {
			Text(title)
				.font(.headline)
				.lineLimit(1)
			Spacer(minLength: 0)
			Text(subtitle)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.lineLimit(1)
			Spacer(minLength: 0)
			Text(detail)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.lineLimit(1)
		}
		.frame(height: 56, alignment: .leading)
		.frame(maxWidth: .infinity, alignment: .leading)
	}

	@ViewBuilder
	private var _icon: some View {
		if let iconURL = iconUrl {
			_lazyIcon(url: iconURL, onError: .fallback)
		} else if let fallback = fallbackIconUrl {
			_lazyIcon(url: fallback, onError: .placeholder)
		} else {
			standardIcon
		}
	}
	
	private enum IconErrorStyle {
		case fallback
		case placeholder
	}
	
	/// Sync memory/disk cache first so tab switch / cell reuse does not flash placeholder.
	/// Keep error handling non-recursive — recursive ViewBuilder previously crashed CI type-check.
	@ViewBuilder
	private func _lazyIcon(url: URL, onError: IconErrorStyle) -> some View {
		let warmed = Self.cachedUIImage(for: url)
		LazyImage(url: url) { state in
			if let image = state.image {
				image.appIconStyle()
			} else if let warmed {
				Image(uiImage: warmed).appIconStyle()
			} else if state.error != nil {
				switch onError {
				case .fallback:
					if let fallback = fallbackIconUrl {
						_fallbackLazyIcon(url: fallback)
					} else {
						standardIcon
					}
				case .placeholder:
					standardIcon
				}
			} else {
				// Cold network load only — no ProgressView (that causes visible flicker).
				standardIcon.opacity(0.35)
			}
		}
		.transaction { $0.animation = nil }
	}
	
	@ViewBuilder
	private func _fallbackLazyIcon(url: URL) -> some View {
		let warmed = Self.cachedUIImage(for: url)
		LazyImage(url: url) { state in
			if let image = state.image {
				image.appIconStyle()
			} else if let warmed {
				Image(uiImage: warmed).appIconStyle()
			} else {
				standardIcon
			}
		}
		.transaction { $0.animation = nil }
	}
	
	var standardIcon: some View {
		Image("App_Unknown")
			.appIconStyle()
	}
	
	/// Immediate image from Nuke memory or disk cache (disk decode is sync for small icons).
	static func cachedUIImage(for url: URL?) -> UIImage? {
		guard let url else { return nil }
		let request = ImageRequest(url: url)
		return ImagePipeline.shared.cache.cachedImage(for: request)?.image
	}
}
