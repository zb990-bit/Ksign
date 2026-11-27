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

    let url: URL

    var body: some View {
        NavigationView {
            ZStack {
                WebViewContainer(
                    url: url,
                    onDownloadStarted: {
                        dismiss()
                        TabRouter.select(.downloader)
                    }
                )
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
