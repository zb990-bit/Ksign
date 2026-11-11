//
//  UDIDCaptureService.swift
//  Ksign
//
//  Open signed Profile Service from i.kyzsalist.cn (in-app Safari).
//  Device POSTs UDID to HTTPS receive; server returns empty Configuration
//  (no webpage). App polls by session id; UDID appears when user returns.
//

import Foundation
import UIKit

@MainActor
final class UDIDCaptureService: ObservableObject {
	static let shared = UDIDCaptureService()

	static let remoteProfileBase = URL(string: "https://i.kyzsalist.cn/api/udid-profile.php")!
	static let remotePollBase = URL(string: "https://i.kyzsalist.cn/api/udid-poll.php")!
	static let sessionTimeout: TimeInterval = 300
	static let pollIntervalNanoseconds: UInt64 = 1_500_000_000

	enum Phase: Equatable {
		case idle
		case preparing
		case waitingInstall
		case failed(String)
	}

	@Published private(set) var phase: Phase = .idle
	/// In-app Safari sheet URL (SFSafariViewController).
	@Published var presentedProfileURL: URL?

	private var timeoutWork: DispatchWorkItem?
	private var sessionID: String?
	private var pollTask: Task<Void, Never>?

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
			phase = .failed(.localized("Could not start UDID capture."))
			return
		}
		comps.queryItems = [URLQueryItem(name: "sid", value: sid)]
		guard let profileURL = comps.url else {
			phase = .failed(.localized("Could not start UDID capture."))
			return
		}

		Task {
			do {
				_ = try await Self.fetchData(from: profileURL)
			} catch {
				// Still open — install flow may work even if warm fetch fails.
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

	/// Legacy deep link fallback (playablesign://udid-done?udid=…).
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
		pollTask = Task { [weak self] in
			while !Task.isCancelled {
				guard let self else { return }
				if case .waitingInstall = self.phase {
					if let udid = await Self.pollUDID(sid: sid) {
						await MainActor.run {
							self.timeoutWork?.cancel()
							self.timeoutWork = nil
							self.stopPolling()
							self.presentedProfileURL = nil
							self.applyCapturedUDID(udid)
							self.phase = .idle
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

	private func stopPolling() {
		pollTask?.cancel()
		pollTask = nil
	}

	private func scheduleTimeout() {
		timeoutWork?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self else { return }
			if case .waitingInstall = self.phase {
				self.stopPolling()
				self.presentedProfileURL = nil
				self.phase = .failed(.localized("Timed out waiting for profile install. Try again."))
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
