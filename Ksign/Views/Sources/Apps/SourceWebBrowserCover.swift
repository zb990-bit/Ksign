//
//  SourceWebBrowserCover.swift
//  Ksign
//
//  软件源「获取」打开网盘/网页地址时的应用内浏览器。
//  页内点到 .ipa / itms-services 仍走 IPADownloadManager（与下载页 WebView 一致）。
//

import SwiftUI

struct SourceWebBrowserCover: View {
	let url: URL
	@StateObject private var downloadManager = IPADownloadManager()

	var body: some View {
		WebViewSheet(downloadManager: downloadManager, url: url)
	}
}
