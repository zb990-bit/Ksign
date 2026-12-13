//
//  UTType+ipa.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import UniformTypeIdentifiers

extension UTType {
	/// 按后缀匹配。Mach-O 会被识别成 public.unix-executable，不能只用 Info.plist 里的自定义标识。
	static var dylib: UTType {
		UTType(filenameExtension: "dylib", conformingTo: .data)
			?? UTType(filenameExtension: "dylib")!
	}

	static var deb: UTType {
		UTType(filenameExtension: "deb", conformingTo: .data)
			?? UTType(filenameExtension: "deb")!
	}

	/// 按后缀匹配，并符合 package，这样选择器会选中整个 .framework，而不是进入目录。
	static var tweakFramework: UTType {
		UTType(filenameExtension: "framework", conformingTo: .package)
			?? UTType(tag: "framework", tagClass: .filenameExtension, conformingTo: .package)
			?? .package
	}

	static var tweakBundle: UTType {
		UTType(filenameExtension: "bundle", conformingTo: .package)
			?? UTType(tag: "bundle", tagClass: .filenameExtension, conformingTo: .package)
			?? .package
	}
}
