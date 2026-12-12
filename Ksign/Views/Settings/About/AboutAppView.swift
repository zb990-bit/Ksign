import SwiftUI
import NimbleExtensions

struct AboutAppSettingsLink: View {
	@ObservedObject var update: AppUpdateService

	var body: some View {
		NavigationLink {
			AboutAppView(update: update)
		} label: {
			HStack(spacing: 12) {
				Label {
					Text("关于应用")
						.foregroundStyle(.primary)
				} icon: {
					Image(systemName: "info.circle")
						.font(.system(size: 19, weight: .semibold))
						.foregroundStyle(Color.accentColor)
						.frame(width: 32, height: 32)
						.background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
				}

				Spacer(minLength: 8)

				AboutAppVersionLabel(version: Bundle.main.version, hasUpdate: update.availableUpdate != nil)
			}
			.padding(.vertical, 4)
			.frame(minHeight: 36)
		}
	}
}

struct AboutAppView: View {
	@ObservedObject var update: AppUpdateService
	@State private var signingCertificateRecognized: Bool?
	@State private var openingDownload = false

	var body: some View {
		List {
			Section {
				appHeader
					.listRowInsets(EdgeInsets())
					.listRowBackground(Color.clear)
					.listRowSeparator(.hidden)
			}

			Section {
				LabeledContent("最新版本") {
					Text(latestVersion)
						.monospacedDigit()
				}

				if let statusMessage {
					Text(statusMessage)
						.foregroundStyle(.secondary)
				}

				if signingCertificateRecognized == false {
					Text("无法识别可玩签自身的签名证书。")
						.foregroundStyle(.secondary)
				}
			}

			Section {
				Button {
					Task { await update.refresh() }
				} label: {
					if update.checkStatus == .checking {
						HStack {
							Text("正在检查更新…")
							Spacer()
							ProgressView()
								.accessibilityHidden(true)
						}
					} else {
						Text("检查更新")
					}
				}
				.disabled(update.checkStatus == .checking)

				if let release = update.availableUpdate, release.selfUpdate || release.url != nil {
					Button("立即更新") { update.showAvailableUpdate() }
				}

				Button("打开下载页") {
					openingDownload = true
					Task {
						defer { openingDownload = false }
						await update.openConfiguredSite()
					}
				}
				.disabled(openingDownload)
			}
		}
		.listStyle(.insetGrouped)
		.navigationTitle("关于应用")
		.navigationBarTitleDisplayMode(.inline)
		.toolbar(.hidden, for: .tabBar)
		.task {
			guard signingCertificateRecognized == nil else { return }
			let recognized = await Task.detached(priority: .utility) {
				SelfUpdateSigningIdentity.hasInstalledSigningCertificate()
			}.value
			if !Task.isCancelled {
				signingCertificateRecognized = recognized
			}
		}
	}

	private var appHeader: some View {
		VStack(spacing: 12) {
			Image(uiImage: AppIconImage.current())
				.appIconStyle(size: 88)
				.accessibilityHidden(true)

			Text(Bundle.main.name)
				.font(.title2.bold())
				.accessibilityAddTraits(.isHeader)

			AboutAppVersionLabel(
				version: "版本 \(Bundle.main.version)",
				hasUpdate: update.availableUpdate != nil
			)
		}
		.frame(maxWidth: .infinity)
		.padding(.top, 40)
		.padding(.bottom, 28)
	}

	private var latestVersion: String {
		guard let release = update.latestRelease else { return "—" }
		if release.version == Bundle.main.version, let build = release.build,
		   build != AppUpdateService.installedBuild {
			return "\(release.version) (\(build))"
		}
		return release.version
	}

	private var statusMessage: LocalizedStringKey? {
		switch update.checkStatus {
		case .idle, .checking:
			return nil
		case .failed:
			return "暂时无法检查更新，请稍后重试。"
		case .checked:
			if update.latestRelease == nil { return "暂未发布更新信息。" }
			return update.availableUpdate == nil ? "没有可用更新。" : nil
		}
	}
}

/// Used by both the Settings row and the About header.
private struct AboutAppVersionLabel: View {
	let version: String
	let hasUpdate: Bool

	var body: some View {
		HStack(spacing: 5) {
			Text(version)
				.font(.subheadline.monospacedDigit())
				.foregroundStyle(.secondary)
				.lineLimit(1)
				.minimumScaleFactor(0.75)
			if hasUpdate {
				Text(verbatim: "NEW")
					.font(.caption2.weight(.bold))
					.foregroundStyle(.white)
					.padding(.horizontal, 6)
					.padding(.vertical, 2)
					.background(Color.red, in: Capsule())
					.fixedSize()
			}
		}
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(hasUpdate ? Text("\(version)，有新版本") : Text(version))
	}
}
