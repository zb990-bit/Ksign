//
//  BulkInstallProgressView.swift
//  Ksign
//
//  Created by Nagata Asami on 27/1/26.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

struct BulkInstallProgressView: View {
	var app: AppInfoPresentable
	@StateObject var viewModel = InstallerStatusViewModel()
	
	@AppStorage("Feather.installationMethod") private var _installationMethod: Int = 0
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 2
	@StateObject var installer: ServerInstaller
	@State private var _triggerInstallWebView = false
	@State private var progressTask: Task<Void, Never>?
	@State private var installTask: Task<Void, Never>?
	@State private var installSlot = BulkInstallSlot()
	@State private var didStartInstall = false
	
	init(app: AppInfoPresentable) {
		self.app = app
		let method = UserDefaults.standard.integer(forKey: "Feather.installationMethod")
		let viewModel = InstallerStatusViewModel(isIdevice: method == 1)
		self._viewModel = StateObject(wrappedValue: viewModel)
		self._installer = StateObject(wrappedValue: ServerInstaller(app: app, viewModel: viewModel))
	}
	
	var body: some View {
		ZStack {
			InstallProgressView(app: app, viewModel: viewModel, compact: true)

			InstallTriggerWebView(
				html: installer.html,
				baseURL: installer.pageEndpoint,
				isActive: _triggerInstallWebView
			)
			.frame(width: 0, height: 0)
			.accessibilityHidden(true)
			.allowsHitTesting(false)
		}
		.onReceive(viewModel.$status) { newStatus in
			if case .ready = newStatus {
				// 完全本地：低版本用 openSensitiveURL；国内/国外保持 WebView
				if _serverMethod == 0 {
					if let url = URL(string: installer.iTunesLink) {
						let opened = UIApplication.openSensitiveURL(url)
						if !opened {
							UIAlertController.showAlertWithOk(
								title: .localized("Install"),
								message: .localized("If no install prompt appeared, trust the local certificate in Settings and ensure playablesign.localhost can resolve on this device.")
							)
						}
					} else {
						UIAlertController.showAlertWithOk(
							title: .localized("Install"),
							message: .localized("Could not build the install link.")
						)
					}
				} else {
					_triggerInstallWebView = true
				}
			}
			
			if case .installing = newStatus {
				if progressTask == nil, let bundleID = app.identifier {
					progressTask = InstallProgressPoller.start(
						bundleID: bundleID,
						viewModel: viewModel
					)
				}
			}
			
			switch newStatus {
			case .completed:
				progressTask?.cancel()
				progressTask = nil
				// Keep audio/server until disappear; release queue so the next app can install.
				installSlot.release()
			case .broken(_):
				progressTask?.cancel()
				progressTask = nil
				BackgroundAudioManager.shared.stop()
				installSlot.release()
			default:
				break
			}
		}
		.onAppear {
			BackgroundAudioManager.shared.start()
			guard !didStartInstall else { return }
			didStartInstall = true
			_install()
		}
		.onDisappear {
			installTask?.cancel()
			installTask = nil
			progressTask?.cancel()
			progressTask = nil
			BackgroundAudioManager.shared.stop()
			installSlot.release()
		}
	}
	
	private func _install() {
		let slot = installSlot
		let app = app
		let viewModel = viewModel
		let installer = installer
		let installationMethod = _installationMethod
		
		installTask = Task {
			let acquired = await slot.acquire()
			guard acquired, !Task.isCancelled else { return }
			
			do {
				let handler = await ArchiveHandler(app: app, viewModel: viewModel)
				try await handler.move()
				guard !Task.isCancelled else {
					await MainActor.run { slot.release() }
					return
				}
				
				let packageUrl = try await handler.archive()
				guard !Task.isCancelled else {
					await MainActor.run { slot.release() }
					return
				}
				
				if installationMethod == 0 {
					await MainActor.run {
						installer.packageUrl = packageUrl
						viewModel.status = .ready
					}
					// Hold the bulk slot until .completed / .broken / disappear.
				} else if installationMethod == 1 {
					let proxy = await InstallationProxy(viewModel: viewModel)
					try await proxy.install(
						at: packageUrl,
						suspend: app.identifier == Bundle.main.bundleIdentifier!
					)
					await MainActor.run {
						slot.release()
					}
				} else {
					await MainActor.run {
						slot.release()
					}
				}
			} catch {
				await MainActor.run {
					HeartbeatManager.shared.start(true)
					slot.release()
				}
			}
		}
	}
}
