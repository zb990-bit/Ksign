//
//  UTType+ipa.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import UniformTypeIdentifiers

extension UTType {
	static var dylib: UTType {
		UTType("nya.asami.dylib")
			?? UTType(filenameExtension: "dylib")!
	}

	static var deb: UTType {
		UTType("nya.asami.deb")
			?? UTType(filenameExtension: "deb")!
	}

	/// 目录型插件。必须符合 com.apple.package，否则 iOS 17+ 的文件选择器会进入目录而不是选中它。
	static var tweakFramework: UTType {
		UTType("nya.asami.framework")
			?? UTType(tag: "framework", tagClass: .filenameExtension, conformingTo: .package)
			?? UTType(filenameExtension: "framework", conformingTo: .package)
			?? UTType(filenameExtension: "framework")!
	}

	static var tweakBundle: UTType {
		UTType("nya.asami.plugin-bundle")
			?? UTType(tag: "bundle", tagClass: .filenameExtension, conformingTo: .package)
			?? UTType(filenameExtension: "bundle", conformingTo: .package)
			?? UTType(filenameExtension: "bundle")!
	}
}
