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

	private let endpoints: [URL] = [
		URL(string: "https://i.kyzsalist.cn/api/device-gate.php")!,
		URL(string: "https://i.kyzsalist.cn/api/device-gate")!,
	]

	func checkOnLaunch() {
		Task { await refresh() }
	}

	func refresh() async {
		guard let udid = BoundDeviceUDID.current else {
			blockResult = nil
			return
		}

		do {
			let result = try await requestGate(udid: udid)
			if result.status == .ok {
				clearHardCache()
				blockResult = nil
			} else {
				persistHardCache(result)
				blockResult = result
			}
		} catch {
			// 网络失败：仅当短缓存里已是拉黑/到期时继续拦截，避免误杀与绕过之间取平衡
			if let cached = loadHardCache(), cached.status != .ok {
				blockResult = cached
			}
		}
	}

	private func requestGate(udid: String) async throws -> DeviceGateResult {
		let body: [String: Any] = [
			"udid": udid,
			"model": UIDevice.current.model,
			"ios_version": UIDevice.current.systemVersion,
			"app_version": Bundle.main.version,
			"bundle_id": Bundle.main.bundleIdentifier ?? "",
		]
		let data = try JSONSerialization.data(withJSONObject: body)

		var lastError: Error?
		for url in endpoints {
			var req = URLRequest(url: url)
			req.httpMethod = "POST"
			req.setValue("application/json", forHTTPHeaderField: "Content-Type")
			req.setValue("Ksign/\(Bundle.main.version)", forHTTPHeaderField: "User-Agent")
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
		guard
			let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
		else {
			throw URLError(.cannotParseResponse)
		}
		let statusRaw = (obj["status"] as? String ?? "ok").lowercased()
		let status = DeviceGateStatus(rawValue: statusRaw) ?? .ok
		let exitAfter: Int = {
			if let i = obj["exit_after"] as? Int { return i }
			if let n = obj["exit_after"] as? NSNumber { return n.intValue }
			if let s = obj["exit_after"] as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) {
				return i
			}
			return status == .blacklisted ? 5 : (status == .expired ? 10 : 0)
		}()
		let floor = status == .blacklisted ? 5 : (status == .expired ? 10 : 0)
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
		guard let status = DeviceGateStatus(rawValue: statusRaw), status != .ok else { return nil }
		return DeviceGateResult(
			status: status,
			title: payload["title"] as? String ?? "",
			message: payload["message"] as? String ?? "",
			exitAfter: payload["exit_after"] as? Int ?? (status == .blacklisted ? 5 : 10),
			expireAt: payload["expire_at"] as? String
		)
	}

	private func clearHardCache() {
		UserDefaults.standard.removeObject(forKey: Self.cacheKey)
	}
}
