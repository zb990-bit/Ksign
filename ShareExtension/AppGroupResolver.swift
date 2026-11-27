//
//  AppGroupResolver.swift
//  ShareExtension
//
//  KYQ / 侧载重签常会改写 App Group ID；运行时探测实际可用分组。
//  SecTask* 在 iOS SDK / APPLICATION_EXTENSION 下对 Swift 不可见，
//  改用 dlsym 运行时解析（符号在 Security.framework 中存在）。
//

import Foundation
import Darwin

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
		// SecTaskCreateFromSelf / SecTaskCopyValueForEntitlement —— 运行时 dlsym
		typealias CreateFn = @convention(c) (CFAllocator?) -> OpaquePointer?
		typealias CopyFn = @convention(c) (
			OpaquePointer?,
			CFString,
			UnsafeMutablePointer<Unmanaged<CFError>?>?
		) -> Unmanaged<CFTypeRef>?
		
		let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
		guard
			let createSym = dlsym(rtldDefault, "SecTaskCreateFromSelf"),
			let copySym = dlsym(rtldDefault, "SecTaskCopyValueForEntitlement")
		else {
			return []
		}
		
		let create = unsafeBitCast(createSym, to: CreateFn.self)
		let copy = unsafeBitCast(copySym, to: CopyFn.self)
		
		guard let task = create(nil) else { return [] }
		var error: Unmanaged<CFError>?
		guard let unmanaged = copy(
			task,
			"com.apple.security.application-groups" as CFString,
			&error
		) else {
			return []
		}
		let value = unmanaged.takeUnretainedValue()
		return (value as? [String]) ?? []
	}
}
