//
//  UDIDCaptureService.swift
//  Ksign
//
//  打开 i.kyzsalist.cn 已签名 Profile Service（应用内 Safari）。
//  设备把 UDID POST 到 HTTPS 回传；服务器返回空 Configuration 结束安装转圈
//  （不打开网页、不自动跳回 App）。App 按 sid 轮询；用户手动返回后即可看到 UDID。
//

import Foundation
import UIKit

@MainActor
final class UDIDCaptureService: ObservableObject {
	static let shared = UDIDCaptureService()

	static let remoteProfileBase = URL(string: "https://i.kyzsalist.cn/api/udid-profile.php")!
	static let remotePollBase = URL(string: "https://i.kyzsalist.cn/api/udid-poll.php")!
	static let sessionTimeout: TimeInterval = 300
	static let pollIntervalNanoseconds: UInt64 = 1_000_000_000

	enum Phase: Equatable {
		case idle
		case preparing
		case waitingInstall
		case failed(String)
	}

	@Published private(set) var phase: Phase = .idle
	@Published var presentedProfileURL: URL?

	private var timeoutWork: DispatchWorkItem?
	private var sessionID: String?
	private var pollTask: Task<Void, Never>?
	private var foregroundObserver: NSObjectProtocol?

	private init() {}

	var isBusy: Bool {
		switch phase {
		case .preparing, .waitingInstall: return true
		default: return false
		}
	}

	func startCapture() {
		guard !isBusy else { return }
		phase = .preparing
		presentedProfileURL = nil
		stopPolling()

		let sid = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
		sessionID = sid
		guard var comps = URLComponents(url: Self.remoteProfileBase, resolvingAgainstBaseURL: false) else {
			phase = .failed("无法开始获取 UDID")
			return
		}
		comps.queryItems = [URLQueryItem(name: "sid", value: sid)]
		guard let profileURL = comps.url else {
			phase = .failed("无法开始获取 UDID")
			return
		}

		Task {
			do {
				_ = try await Self.fetchData(from: profileURL)
			} catch {
				// 仍尝试打开；暖机失败不阻断安装。
			}
			phase = .waitingInstall
			scheduleTimeout()
			presentedProfileURL = profileURL
			startPolling(sid: sid)
		}
	}

	func dismissBrowser() {
		presentedProfileURL = nil
	}

	func cancel() {
		timeoutWork?.cancel()
		timeoutWork = nil
		stopPolling()
		sessionID = nil
		presentedProfileURL = nil
		phase = .idle
	}

	/// 兼容旧深度链接；当前主流程不依赖自动跳转。
	func handleDoneURL(_ url: URL) {
		timeoutWork?.cancel()
		timeoutWork = nil
		stopPolling()
		presentedProfileURL = nil
		if let udid = url.queryValue(for: "udid")?.trimmingCharacters(in: .whitespacesAndNewlines),
		   UDIDLocalHTTPServer.isValidUDID(udid) {
			applyCapturedUDID(udid)
		}
		phase = .idle
	}

	private func applyCapturedUDID(_ udid: String) {
		UserDefaults.standard.set(udid, forKey: BoundDeviceUDID.defaultsKey)
		NotificationCenter.default.post(name: .boundDeviceUDIDDidChange, object: udid)
	}

	private func startPolling(sid: String) {
		stopPolling()
		foregroundObserver = NotificationCenter.default.addObserver(
			forName: UIApplication.willEnterForegroundNotification,
			object: nil,
			queue: .main
		) { [weak self] _ in
			Task { @MainActor in
				guard let self, case .waitingInstall = self.phase else { return }
				if let udid = await Self.pollUDID(sid: sid) {
					self.finishWithUDID(udid)
				}
			}
		}

		pollTask = Task { [weak self] in
			while !Task.isCancelled {
				guard let self else { return }
				if case .waitingInstall = self.phase {
					if let udid = await Self.pollUDID(sid: sid) {
						await MainActor.run {
							self.finishWithUDID(udid)
						}
						return
					}
				} else {
					return
				}
				try? await Task.sleep(nanoseconds: Self.pollIntervalNanoseconds)
			}
		}
	}

	private func finishWithUDID(_ udid: String) {
		timeoutWork?.cancel()
		timeoutWork = nil
		stopPolling()
		presentedProfileURL = nil
		applyCapturedUDID(udid)
		phase = .idle
	}

	private func stopPolling() {
		pollTask?.cancel()
		pollTask = nil
		if let foregroundObserver {
			NotificationCenter.default.removeObserver(foregroundObserver)
			self.foregroundObserver = nil
		}
	}

	private func scheduleTimeout() {
		timeoutWork?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self else { return }
			if case .waitingInstall = self.phase {
				self.stopPolling()
				self.presentedProfileURL = nil
				self.phase = .failed("等待安装描述文件超时，请重试。")
			}
		}
		timeoutWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionTimeout, execute: work)
	}

	private static func pollUDID(sid: String) async -> String? {
		guard var comps = URLComponents(url: remotePollBase, resolvingAgainstBaseURL: false) else { return nil }
		comps.queryItems = [URLQueryItem(name: "sid", value: sid)]
		guard let url = comps.url else { return nil }
		do {
			let data = try await fetchData(from: url)
			guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
			      let udid = obj["udid"] as? String,
			      UDIDLocalHTTPServer.isValidUDID(udid) else {
				return nil
			}
			return udid.trimmingCharacters(in: .whitespacesAndNewlines)
		} catch {
			return nil
		}
	}

	private static func fetchData(from url: URL) async throws -> Data {
		var request = URLRequest(url: url)
		request.timeoutInterval = 20
		request.setValue("PlayableSign-UDID", forHTTPHeaderField: "User-Agent")
		let (data, response) = try await URLSession.shared.data(for: request)
		guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
			throw URLError(.badServerResponse)
		}
		return data
	}
}
