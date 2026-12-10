//
//  WebViewSheet.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import WebKit

struct WebViewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isResolvingShare = false

    let url: URL
    var packageTaskID: String? = nil

    var body: some View {
        NavigationView {
            ZStack {
                WebViewContainer(
                    url: url,
                    packageTaskID: packageTaskID,
                    onDownloadStarted: {
                        dismiss()
                        TabRouter.select(.downloader)
                    },
                    onShareResolutionChanged: { isResolvingShare = $0 }
                )
                .allowsHitTesting(!isResolvingShare)

                if isResolvingShare {
                    ProgressView(String.localized("Looking for another download server…"))
                        .padding()
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .navigationTitle(.localized("Web Browser"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(.localized("Close")) {
                        dismiss()
                    }
                }
            }
        }
    }
}
