//
//  UDIDCaptureService.swift
//  Ksign
//
//  Download signed Profile Service from i.kyzsalist.cn (in-app Safari).
//  Device POSTs UDID to HTTPS receive endpoint; server 301 finishes install
//  and redirects back via playablesign://udid-done?udid=
//

import Foundation
import UIKit

@MainActor
final class UDIDCaptureService: ObservableObject {
	static let shared = UDIDCaptureService()

	static let remoteProfileURL = URL(string: "https://i.kyzsalist.cn/api/udid-profile.php")!
	static let sessionTimeout: TimeInterval = 300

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

		// Warm the endpoint, then open the signed profile in-app (not Safari.app).
		Task {
			do {
				_ = try await Self.pingRemoteProfile()
			} catch {
				// Still try opening — profile API may work even if HEAD/GET warm fails oddly.
			}
			phase = .waitingInstall
			scheduleTimeout()
			presentedProfileURL = Self.remoteProfileURL
		}
	}

	func dismissBrowser() {
		presentedProfileURL = nil
	}

	func cancel() {
		timeoutWork?.cancel()
		timeoutWork = nil
		presentedProfileURL = nil
		phase = .idle
	}

	/// playablesign://udid-done?udid=…
	func handleDoneURL(_ url: URL) {
		timeoutWork?.cancel()
		timeoutWork = nil
		presentedProfileURL = nil

		if let udid = url.queryValue(for: "udid")?.trimmingCharacters(in: .whitespacesAndNewlines),
		   UDIDLocalHTTPServer.isValidUDID(udid) {
			UserDefaults.standard.set(udid, forKey: BoundDeviceUDID.defaultsKey)
			NotificationCenter.default.post(name: .boundDeviceUDIDDidChange, object: udid)
		}
		phase = .idle
	}

	private func scheduleTimeout() {
		timeoutWork?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self else { return }
			if case .waitingInstall = self.phase {
				self.presentedProfileURL = nil
				self.phase = .failed(.localized("Timed out waiting for profile install. Try again."))
			}
		}
		timeoutWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionTimeout, execute: work)
	}

	private static func pingRemoteProfile() async throws -> Data {
		var request = URLRequest(url: remoteProfileURL)
		request.timeoutInterval = 20
		request.setValue("PlayableSign-UDID", forHTTPHeaderField: "User-Agent")
		let (data, response) = try await URLSession.shared.data(for: request)
		guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
			throw URLError(.badServerResponse)
		}
		return data
	}
}
