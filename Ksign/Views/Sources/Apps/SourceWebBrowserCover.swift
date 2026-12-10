//
//  SourceWebBrowserCover.swift
//  Ksign
//
//  软件源「获取」打开网盘/网页地址时的应用内浏览器。
//  页内 .ipa / itms-services → DownloadManager（进度 + 导入资料库）；
//  其它可下载格式（zip 等）→ IPADownloadManager（保存到 Downloads）。
//

import SwiftUI

struct SourceWebBrowserCover: View {
	let url: URL
	var packageTaskID: String? = nil

	var body: some View {
		WebViewSheet(url: url, packageTaskID: packageTaskID)
	}
}
