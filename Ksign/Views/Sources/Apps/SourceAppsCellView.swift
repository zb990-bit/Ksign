//
//  SourceAppsCellView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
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
                    subtitle: Self.appDescription(app: app),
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
                // 固定尾部宽度，保证「获取 / 进度圈 / 完成」左右居中对齐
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
    
    static func appDescription(app: ASRepository.App) -> String {
        let optionalComponents: [String?] = [
            app.currentVersion,
            app.currentDescription ?? .localized("An awesome application")
        ]
        
        let components: [String] = optionalComponents.compactMap { value in
            guard
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmed.isEmpty
            else {
                return nil
            }
            
            return trimmed
        }
        
        return components.joined(separator: " • ")
    }
}
