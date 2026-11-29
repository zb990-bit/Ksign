//
//  EntitlementChineseTitle.swift
//  Feather
//
//  Short Chinese labels for provisioning entitlements.
//

import Foundation

enum EntitlementChineseTitle {
	static func title(for key: String) -> String {
		if let mapped = map[key] { return mapped }
		// Strip common prefixes for a shorter fallback
		var k = key
		for prefix in ["com.apple.developer.", "com.apple.security.", "com.apple."] {
			if k.hasPrefix(prefix) {
				k = String(k.dropFirst(prefix.count))
				break
			}
		}
		return map[k] ?? key
	}
	
	private static let map: [String: String] = [
		"application-identifier": "应用标识符",
		"com.apple.developer.team-identifier": "团队标识符",
		"team-identifier": "团队标识符",
		"aps-environment": "推送环境",
		"get-task-allow": "允许调试",
		"keychain-access-groups": "钥匙串访问组",
		"application-groups": "应用分组",
		"com.apple.security.application-groups": "应用分组",
		"com.apple.developer.associated-domains": "关联域名",
		"associated-domains": "关联域名",
		"com.apple.developer.applesignin": "通过 Apple 登录",
		"applesignin": "通过 Apple 登录",
		"com.apple.developer.ClassKit-environment": "ClassKit 环境",
		"ClassKit-environment": "ClassKit 环境",
		"com.apple.developer.authentication-services.autofill-credential-provider": "自动填充凭据",
		"authentication-services.autofill-credential-provider": "自动填充凭据",
		"com.apple.developer.coremedia.hls.low-latency": "低延迟 HLS",
		"coremedia.hls.low-latency": "低延迟 HLS",
		"com.apple.developer.default-data-protection": "默认数据保护",
		"default-data-protection": "默认数据保护",
		"com.apple.developer.devicecheck.appattest-environment": "App Attest 环境",
		"devicecheck.appattest-environment": "App Attest 环境",
		"com.apple.developer.game-center": "Game Center",
		"game-center": "Game Center",
		"com.apple.developer.healthkit": "健康",
		"healthkit": "健康",
		"com.apple.developer.healthkit.access": "健康访问",
		"com.apple.developer.homekit": "家庭",
		"homekit": "家庭",
		"com.apple.developer.in-app-payments": "Apple Pay",
		"in-app-payments": "Apple Pay",
		"com.apple.developer.networking.networkextension": "网络扩展",
		"networking.networkextension": "网络扩展",
		"com.apple.developer.networking.vpn.api": "个人 VPN",
		"networking.vpn.api": "个人 VPN",
		"com.apple.developer.networking.wifi-info": "无线局域网信息",
		"networking.wifi-info": "无线局域网信息",
		"com.apple.developer.siri": "Siri",
		"siri": "Siri",
		"com.apple.developer.ubiquity-kvstore-identifier": "iCloud 键值存储",
		"ubiquity-kvstore-identifier": "iCloud 键值存储",
		"com.apple.developer.icloud-container-identifiers": "iCloud 容器",
		"icloud-container-identifiers": "iCloud 容器",
		"com.apple.developer.icloud-services": "iCloud 服务",
		"icloud-services": "iCloud 服务",
		"com.apple.developer.ubiquity-container-identifiers": "iCloud 容器标识",
		"com.apple.developer.user-fonts": "用户字体",
		"user-fonts": "用户字体",
		"com.apple.developer.kernel.extended-virtual-addressing": "扩展虚拟寻址",
		"com.apple.developer.kernel.increased-memory-limit": "提高内存限制",
		"com.apple.developer.networking.multicast": "组播网络",
		"com.apple.developer.push-to-talk": "对讲",
		"com.apple.developer.weatherkit": "天气",
		"com.apple.developer.media-device-discovery-extension": "媒体设备发现",
		"com.apple.developer.carplay-audio": "CarPlay 音频",
		"com.apple.developer.carplay-communication": "CarPlay 通信",
		"com.apple.developer.carplay-maps": "CarPlay 地图",
		"com.apple.developer.carplay-messaging": "CarPlay 信息",
		"com.apple.developer.carplay-parking": "CarPlay 停车",
		"com.apple.developer.carplay-charging": "CarPlay 充电",
		"com.apple.developer.proximity-reader.payment.acceptance": "近场支付受理",
		"com.apple.developer.sustained-execution": "持续执行",
		"com.apple.developer.enhanced-background-remains-active": "增强后台保持",
		"com.apple.developer.journal.allow": "日记访问",
		"com.apple.developer.matter.allow-setup-payload": "Matter 配置",
		"inter-app-audio": "应用间音频",
		"com.apple.security.exception.files.absolute-path.read-only": "绝对路径只读",
		"com.apple.security.exception.files.absolute-path.read-write": "绝对路径读写",
		"com.apple.security.exception.files.home-relative-path.read-only": "主目录相对只读",
		"com.apple.security.exception.files.home-relative-path.read-write": "主目录相对读写",
		"com.apple.security.exception.mach-lookup.global-name": "Mach 全局查找",
		"com.apple.security.temporary-exception.mach-lookup.global-name": "临时 Mach 查找",
		"com.apple.security.network.client": "出站网络",
		"com.apple.security.network.server": "入站网络",
		"beta-reports-active": "测试版反馈",
		"com.apple.developer.networking.HotspotHelper": "热点助手",
		"com.apple.developer.access-wifi-info": "访问 Wi‑Fi 信息",
		"com.apple.external-accessory.wireless-configuration": "无线配件配置",
		"com.apple.developer.device-information.user-assigned-device-name": "用户设备名称",
		"com.apple.developer.usernotifications.communication": "通信通知",
		"com.apple.developer.usernotifications.time-sensitive": "时效性通知",
		"com.apple.developer.sensitivecontent.filter": "敏感内容过滤",
		"com.apple.developer.avfoundation.multitasking-camera-access": "多任务相机",
		"com.apple.developer.associated-appclip-app-identifiers": "App Clip 关联",
		"com.apple.developer.on-demand-install-capable": "按需安装",
		"com.apple.developer.parent-application-identifiers": "父应用标识",
		"com.apple.application-identifier": "应用标识符",
	]
}
