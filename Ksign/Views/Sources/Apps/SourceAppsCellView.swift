//
//  SourceAppsCellView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NimbleExtensions
import Combine
import NukeUI

// thats a whole pharaghraph of codes
struct SourceAppsCellView: View {
    @AppStorage("Feather.storeCellAppearance") private var _storeCellAppearance: Int = 0
    
    var source: ASRepository
    var app: ASRepository.App
    
    var body: some View {
        VStack {
            HStack(alignment: .center, spacing: 10) {
                FRIconCellView(
                    title: app.currentName,
                    subtitle: Self.appVersionText(app: app),
                    detail: _storeCellAppearance == 0 ? Self.appIntroText(app: app) : nil,
                    // 优先应用图标；失败/缺失时用软件源后台配置的图标
                    iconUrl: ASFlexibleURL.preferHTTPS(app.iconURL),
                    fallbackIconUrl: ASFlexibleURL.preferHTTPS(source.iconURL ?? source.currentIconURL)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottomLeading) {
                    if app.iconURL != nil,
                       let iconURL = ASFlexibleURL.preferHTTPS(source.iconURL ?? source.currentIconURL) {
                        let warmed = FRIconCellView.cachedUIImage(for: iconURL)
                        LazyImage(url: iconURL) { state in
                            if let image = state.image {
                                image
                                    .appIconStyle(size: 20, isCircle: true, background: Color(uiColor: .secondarySystemBackground))
                                    .offset(x: 41, y: 4)
                            } else if let warmed {
                                Image(uiImage: warmed)
                                    .appIconStyle(size: 20, isCircle: true, background: Color(uiColor: .secondarySystemBackground))
                                    .offset(x: 41, y: 4)
                            }
                        }
                        .transaction { $0.animation = nil }
                    }
                }
                // 获取、下载进度和完成状态共用同一个尾部胶囊。
                DownloadButtonView(source: source, app: app)
            }
            
            if
                _storeCellAppearance != 0,
                let desc = app.softwareNotes ?? app.localizedDescription
            {
                Text(desc)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .padding(.top, 2)
            }
        }
    }
    
    static func appVersionText(app: ASRepository.App) -> String {
        let version = app.currentVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sizeText = appSizeText(app: app)
        switch (version.isEmpty, sizeText.isEmpty) {
        case (false, false):
            return "\(version) • \(sizeText)"
        case (false, true):
            return version
        case (true, false):
            return sizeText
        case (true, true):
            return ""
        }
    }

    static func appSizeText(app: ASRepository.App) -> String {
        // 与介绍页「大小」同一字段、同一格式
        guard let size = app.size else { return "" }
        return size.formattedByteCount
    }

    static func appIntroText(app: ASRepository.App) -> String {
        let raw = app.currentDescription ?? .localized("An awesome application")
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
