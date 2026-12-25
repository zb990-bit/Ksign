//
//  DeviceGateService.swift
//  Ksign
//
//  对接 i.kyzsalist.cn 设备到期 / 黑名单门禁。
//

import Foundation
import UIKit
import Combine

enum DeviceGateStatus: String {
	case ok
	case expired
	case blacklisted
}

struct DeviceGateResult: Equatable {
	let status: DeviceGateStatus
	let title: String
	let message: String
	let exitAfter: Int
	let expireAt: String?
}

@MainActor
final class DeviceGateService: ObservableObject {
	static let shared = DeviceGateService()

	@Published private(set) var blockResult: DeviceGateResult?

	private static let cacheKey = "kyq.deviceGate.cache.v1"
	private static let cacheTTL: TimeInterval = 6 * 3600
	private var didStartLaunchCheck = false

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/device-gate.php")!,
		URL(string: "https://i.kyzsalist.cn/api/device-gate")!,
	]

	private init() {
		// 冷启动先吃本地硬缓存，首帧就能盖住界面，避免网络回来才弹、看起来像闪退
		if let cached = loadHardCache(), cached.status != .ok {
			blockResult = cached
			AppLockWindow.present(cached.lockNotice)
		}
	}

	func checkOnLaunch() {
		guard !didStartLaunchCheck else { return }
		didStartLaunchCheck = true
		Task { await refresh(retryUDID: true) }
	}

	func refresh(retryUDID: Bool = false) async {
		var udid = BoundDeviceUDID.current
		if udid == nil, retryUDID {
			for _ in 0..<8 {
				try? await Task.sleep(nanoseconds: 250_000_000)
				udid = BoundDeviceUDID.current
				if udid != nil { break }
			}
		}
		guard let udid else {
			// 无绑定 UDID 时不拦截；若已有缓存拦截则保持
			return
		}

		do {
			let result = try await requestGate(udid: udid)
			apply(result)
		} catch {
			// 网络失败：仅当短缓存里已是拉黑/到期时继续拦截
			if let cached = loadHardCache(), cached.status != .ok {
				apply(cached)
			}
		}
	}

	private func apply(_ result: DeviceGateResult) {
		if result.status == .ok {
			clearHardCache()
			blockResult = nil
			AppLockWindow.dismissGate()
			return
		}
		persistHardCache(result)
		blockResult = result
		AppLockWindow.present(result.lockNotice)
	}

	private func requestGate(udid: String) async throws -> DeviceGateResult {
		let body: [String: Any] = [
			"udid": udid,
			// UIDevice.model 只有「iPhone」；用硬件标识映射具体型号
			"model": DeviceModelInfo.displayName,
			"machine": DeviceModelInfo.machineIdentifier,
			"ios_version": UIDevice.current.systemVersion,
			"app_version": Bundle.main.version,
			"bundle_id": Bundle.main.bundleIdentifier ?? "",
		]
		// AES-GCM 加密封装；服务端兼容旧明文
		let data = try APICrypto.sealJSONObject(body)

		var lastError: Error?
		for url in endpoints {
			var req = URLRequest(url: url)
			req.httpMethod = "POST"
			req.setValue("application/json", forHTTPHeaderField: "Content-Type")
			req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
			req.setValue("1", forHTTPHeaderField: "X-Ksign-Enc")
			req.timeoutInterval = 12
			req.httpBody = data
			do {
				let (respData, response) = try await URLSession.shared.data(for: req)
				guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
					continue
				}
				return try Self.parse(respData)
			} catch {
				lastError = error
			}
		}
		throw lastError ?? URLError(.badServerResponse)
	}

	private static func parse(_ data: Data) throws -> DeviceGateResult {
		let obj = try APICrypto.openJSONObjectCompatible(data)
		let statusRaw = (obj["status"] as? String ?? "ok").lowercased()
		let status = Self.normalizedStatus(statusRaw)
		let exitAfter: Int = {
			if let i = obj["exit_after"] as? Int { return i }
			if let n = obj["exit_after"] as? NSNumber { return n.intValue }
			if let s = obj["exit_after"] as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) {
				return i
			}
			return status == .blacklisted ? 8 : (status == .expired ? 10 : 0)
		}()
		let floor = status == .blacklisted ? 8 : (status == .expired ? 10 : 0)
		return DeviceGateResult(
			status: status,
			title: (obj["title"] as? String) ?? "",
			message: (obj["message"] as? String) ?? "",
			exitAfter: status == .ok ? 0 : max(floor, exitAfter),
			expireAt: obj["expire_at"] as? String
		)
	}

	private func persistHardCache(_ result: DeviceGateResult) {
		let payload: [String: Any] = [
			"status": result.status.rawValue,
			"title": result.title,
			"message": result.message,
			"exit_after": result.exitAfter,
			"expire_at": result.expireAt as Any,
			"saved_at": Date().timeIntervalSince1970,
		]
		UserDefaults.standard.set(payload, forKey: Self.cacheKey)
	}

	private func loadHardCache() -> DeviceGateResult? {
		guard let payload = UserDefaults.standard.dictionary(forKey: Self.cacheKey) else { return nil }
		let savedAt = payload["saved_at"] as? TimeInterval ?? 0
		guard Date().timeIntervalSince1970 - savedAt <= Self.cacheTTL else {
			clearHardCache()
			return nil
		}
		let statusRaw = (payload["status"] as? String ?? "ok")
		let status = Self.normalizedStatus(statusRaw)
		guard status != .ok else { return nil }
		return DeviceGateResult(
			status: status,
			title: payload["title"] as? String ?? "",
			message: payload["message"] as? String ?? "",
			exitAfter: payload["exit_after"] as? Int ?? (status == .blacklisted ? 8 : 10),
			expireAt: payload["expire_at"] as? String
		)
	}

	private func clearHardCache() {
		UserDefaults.standard.removeObject(forKey: Self.cacheKey)
	}

	private static func normalizedStatus(_ raw: String) -> DeviceGateStatus {
		switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
		case "blacklisted", "blacklist", "blocked", "block":
			return .blacklisted
		case "expired", "expire":
			return .expired
		default:
			let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			return DeviceGateStatus(rawValue: value) ?? .ok
		}
	}
}
