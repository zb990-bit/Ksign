//
//  AppGroupResolver.swift
//  ShareExtension
//
//  KYQ / 侧载重签常会改写 App Group ID；运行时探测实际可用分组。
//

import Foundation
import Security

enum AppGroupResolver {
	static let preferredID = "group.cn.kyzsalist.PlayableSign"
	
	/// 返回当前进程可写的 App Group（优先官方 ID，其次签名里的分组）。
	static func activeGroupID() -> String? {
		for id in candidateIDs() {
			guard let root = FileManager.default.containerURL(
				forSecurityApplicationGroupIdentifier: id
			) else { continue }
			let probe = root.appendingPathComponent(".ksign_group_probe")
			do {
				try Data("1".utf8).write(to: probe, options: .atomic)
				try FileManager.default.removeItem(at: probe)
				return id
			} catch {
				continue
			}
		}
		return nil
	}
	
	static func candidateIDs() -> [String] {
		var ids: [String] = [preferredID]
		for id in entitlementAppGroups() where !ids.contains(id) {
			ids.append(id)
		}
		return ids
	}
	
	static func entitlementAppGroups() -> [String] {
		var staticCode: SecStaticCode?
		let status = SecStaticCodeCreateWithPath(
			Bundle.main.bundleURL as CFURL,
			[],
			&staticCode
		)
		guard status == errSecSuccess, let staticCode else { return [] }
		
		var info: CFDictionary?
		let copyStatus = SecCodeCopySigningInformation(
			staticCode,
			SecCSFlags(rawValue: kSecCSSigningInformation),
			&info
		)
		guard copyStatus == errSecSuccess,
			  let dict = info as? [String: Any] else {
			return []
		}
		
		let entitlements =
			(dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any])
			?? [:]
		return (entitlements["com.apple.security.application-groups"] as? [String]) ?? []
	}
}
