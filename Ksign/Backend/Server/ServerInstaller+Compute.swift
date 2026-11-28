//
//  Server+Compute.swift
//  feather
//
//  Created by samara on 22.08.2024.
//  Copyright © 2024 Lakr Aream. All Rights Reserved.
//  ORIGINALLY LICENSED UNDER GPL-3.0, MODIFIED FOR USE FOR FEATHER
//

import Foundation
import UIKit.UIGraphicsImageRenderer

extension ServerInstaller {
	var plistEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = ServerInstaller.usesExternalManifestServer() ? "http" : "https"
		comps.host = Self.sni
		comps.path = "/\(id).plist"
		comps.port = port
		return comps.url!
	}

	var payloadEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = ServerInstaller.usesExternalManifestServer() ? "http" : "https"
		comps.host = Self.sni
		comps.path = "/\(id).ipa"
		comps.port = port
		return comps.url!
	}
	
	var pageEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = ServerInstaller.usesExternalManifestServer() ? "http" : "https"
		comps.host = Self.sni
		comps.path = "/install"
		comps.port = port
		return comps.url!
	}
	
	/// 国外=palera.in；国内=i.kyzsalist.cn
	private var externalManifestBaseURL: String {
		switch ServerInstaller.getServerMethod() {
		case 2:
			return "https://i.kyzsalist.cn/genPlist.php"
		default:
			return "https://api.palera.in/genPlist"
		}
	}
	
	var externalServerLink: String {
		let bundleId = app.identifier ?? ""
		let name = app.name ?? "App"
		let version = app.version ?? "0"
		let baseUrl = "\(externalManifestBaseURL)?bundleid=\(bundleId)&name=\(name)&version=\(version)&fetchurl=\(self.payloadEndpoint.absoluteString)"
		let encodedBaseUrl = baseUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? baseUrl
		return encodedBaseUrl.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? encodedBaseUrl
	}

	var iTunesLink: String {
		// 低版本 iOS 对嵌套 https URL 更严，须编码；国内/国外走 iTunesLinkExternal，不受影响
		let raw = plistEndpoint.absoluteString
		let encoded = raw.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? raw
		return _iTunesLink(with: encoded)
	}
	
	var iTunesLinkExternal: String {
		_iTunesLink(with: externalServerLink)
	}
	
	private func _iTunesLink(with url: String) -> String {
		return "itms-services://?action=download-manifest&url=\(url)"
	}

	var displayImageSmallEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = "https"
		comps.host = Self.sni
		comps.path = "/app57x57.png"
		comps.port = port
		return comps.url!
	}

	var displayImageLargeEndpoint: URL {
		var comps = URLComponents()
		comps.scheme = "https"
		comps.host = Self.sni
		comps.path = "/app512x512.png"
		comps.port = port
		return comps.url!
	}
	
	var displayImageSmallData: Data {
		_createIcon(57)
	}
	
	var displayImageLargeData: Data {
		_createIcon(512)
	}
	
	private func _createIcon(_ r: CGFloat) -> Data {
		let renderer = UIGraphicsImageRenderer(size: .init(width: r, height: r))
		let image = renderer.image { ctx in
			UIColor.accent.setFill()
			ctx.fill(.init(x: 0, y: 0, width: r, height: r))
		}
		return image.pngData() ?? Data()
	}

	var html: String {
		let link = ServerInstaller.usesExternalManifestServer()
			? iTunesLinkExternal
			: iTunesLink
		return """
		<html style="background-color: black;">
		<script type="text/javascript">window.location="\(link)"</script>
		</html>
		"""
	}

	var installManifest: [String: Any] {
		let displayURL: String = {
			if ServerInstaller.usesExternalManifestServer() {
				return "https://raw.githubusercontent.com/Nyasami/Ksign/refs/heads/main/Ksign/Resources/Assets.xcassets/AppIcons/AppIcon.appiconset/Ksign-default.png"
			}
			// 完全本地：图标也走本机 HTTPS，避免外网依赖
			return displayImageSmallEndpoint.absoluteString
		}()
		return [
		"items": [[
			"assets": [
				[
					"kind": "software-package",
					"url": payloadEndpoint.absoluteString,
				],
				[
					"kind": "display-image",
					"url": displayURL,
				],
			],
			"metadata": [
				"bundle-identifier": app.identifier,
				"bundle-version": app.version,
				"kind": "software",
				"title": app.name,
			],
		],],
	]
	}

	var installManifestData: Data {
		(try? PropertyListSerialization.data(
			fromPropertyList: installManifest,
			format: .xml,
			options: .zero
		)) ?? .init()
	}
}
