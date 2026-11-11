//
//  UDIDCaptureService.swift
//  Ksign
//
//  Fetch signed profile from i.kyzsalist.cn, serve on 127.0.0.1, capture UDID locally.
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
		case success(String)
		case failed(String)
	}

	@Published private(set) var phase: Phase = .idle

	private var server: UDIDLocalHTTPServer?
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
		stopServer()

		Task {
			let profileData: Data
			do {
				profileData = try await Self.fetchRemoteProfile()
			} catch {
				// Fallback: unsigned local profile (may show as unverified in Settings).
				let callback = "http://127.0.0.1:\(UDIDLocalHTTPServer.preferredPort)\(UDIDLocalHTTPServer.callbackPath)"
				profileData = UDIDLocalHTTPServer.makeUnsignedProfileXML(callbackURL: callback)
			}

			do {
				let server = UDIDLocalHTTPServer(profileData: profileData) { [weak self] udid in
					Task { @MainActor in
						self?.handleCaptured(udid: udid)
					}
				}
				try server.start()
				self.server = server
				phase = .waitingInstall
				scheduleTimeout()

				await MainActor.run {
					UIApplication.shared.open(server.profileURL, options: [:], completionHandler: nil)
				}
			} catch {
				phase = .failed(.localized("Could not start local UDID service. Port may be in use."))
				stopServer()
			}
		}
	}

	func cancel() {
		timeoutWork?.cancel()
		timeoutWork = nil
		stopServer()
		phase = .idle
	}

	private func handleCaptured(udid: String) {
		timeoutWork?.cancel()
		timeoutWork = nil
		UserDefaults.standard.set(udid, forKey: BoundDeviceUDID.defaultsKey)
		phase = .success(udid)
		// Keep server briefly so iOS can finish the HTTP exchange, then stop.
		DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
			self?.stopServer()
		}
	}

	private func scheduleTimeout() {
		timeoutWork?.cancel()
		let work = DispatchWorkItem { [weak self] in
			guard let self else { return }
			if case .waitingInstall = self.phase {
				self.stopServer()
				self.phase = .failed(.localized("Timed out waiting for profile install. Try again."))
			}
		}
		timeoutWork = work
		DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionTimeout, execute: work)
	}

	private func stopServer() {
		server?.stop()
		server = nil
	}

	private static func fetchRemoteProfile() async throws -> Data {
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
