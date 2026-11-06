//
//  SourceWebBrowserCover.swift
//  Ksign
//
//  软件源「获取」打开网盘/网页地址时的应用内浏览器。
//  页内 .ipa / itms-services 走 DownloadManager（下载页进度 + 自动导入资料库）。
//

import SwiftUI

struct SourceWebBrowserCover: View {
	let url: URL

	var body: some View {
		WebViewSheet(url: url)
	}
}
