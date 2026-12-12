//
//  AppUpdatePromptView.swift
//  Ksign
//
//  版本提示与自更新确认；保留原下载入口。
//

import SwiftUI

struct AppUpdatePromptView: View {
	let info: AppUpdateInfo
	let hasCredential: Bool
	let isWorking: Bool
	let status: String?
	var onUpdate: () -> Void
	var onSelfUpdate: (String) -> Void
	var onLater: () -> Void
	@State private var showConsent = false
	@State private var credential = ""

	var body: some View {
		ZStack {
			Color.black.opacity(0.45)
				.ignoresSafeArea()
				.onTapGesture { /* 点遮罩不关闭，避免误触 */ }

			VStack(spacing: 0) {
				HStack(spacing: 12) {
					ZStack {
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color(red: 0.18, green: 0.72, blue: 0.45))
						Image(systemName: "arrow.down.app.fill")
							.font(.system(size: 18, weight: .semibold))
							.foregroundStyle(.white)
					}
					.frame(width: 36, height: 36)

					VStack(alignment: .leading, spacing: 2) {
						Text(info.title)
							.font(.headline.weight(.bold))
						Text(info.subtitle.isEmpty ? "v\(info.version)" : info.subtitle)
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
					Spacer(minLength: 0)
				}
				.padding(.horizontal, 20)
				.padding(.top, 20)
				.padding(.bottom, 14)

				VStack(alignment: .leading, spacing: 10) {
					HStack(spacing: 6) {
						Image(systemName: "doc.text")
							.font(.caption.weight(.semibold))
						Text("更新内容")
							.font(.subheadline.weight(.semibold))
						Spacer()
						Text("v\(info.version)")
							.font(.caption.weight(.medium))
							.foregroundStyle(.secondary)
					}

					ScrollView {
						Text(displayChangelog)
							.font(.subheadline)
							.foregroundStyle(.primary)
							.frame(maxWidth: .infinity, alignment: .leading)
							.multilineTextAlignment(.leading)
							.textSelection(.enabled)
					}
					.frame(maxHeight: 220)
				}
				.padding(14)
				.background(
					RoundedRectangle(cornerRadius: 14, style: .continuous)
						.fill(Color(uiColor: .secondarySystemBackground))
				)
				.padding(.horizontal, 20)

				VStack(spacing: 12) {
					if showConsent {
						Text("继续后，可玩签会验证签名并将匹配的 P12、描述文件和密码发送给 kyq.kyzsapp.com，仅用于签署本次更新。")
							.font(.caption)
							.foregroundStyle(.secondary)
							.fixedSize(horizontal: false, vertical: true)
						SecureField(hasCredential ? "更换设备更新凭证（选填）" : "请输入 KYQ 设备更新凭证", text: $credential)
							.textInputAutocapitalization(.never)
							.autocorrectionDisabled()
							.textFieldStyle(.roundedBorder)
							.disabled(isWorking)
					}
					if let status {
						HStack(spacing: 8) {
							if isWorking { ProgressView() }
							Text(status)
								.font(.footnote)
								.foregroundStyle(.secondary)
								.fixedSize(horizontal: false, vertical: true)
						}
						.accessibilityElement(children: .combine)
					}
					Button {
						if info.selfUpdate {
							if showConsent {
								onSelfUpdate(credential)
								credential = ""
							} else {
								showConsent = true
							}
						} else {
							onUpdate()
						}
					} label: {
						Text(showConsent ? (status == nil ? "同意并检查更新" : "继续更新 / 查询") : "立即更新")
							.font(.subheadline.weight(.semibold))
							.frame(maxWidth: .infinity)
							.padding(.vertical, 10)
							.foregroundStyle(.white)
							.background(
								Capsule()
									.fill(Color(red: 0.12, green: 0.55, blue: 0.38))
							)
					}
					.buttonStyle(.plain)
					.disabled(isWorking || (!info.selfUpdate && info.url == nil))
					.opacity(isWorking || (!info.selfUpdate && info.url == nil) ? 0.45 : 1)

					if info.selfUpdate && info.url != nil {
						Button("使用原下载入口", action: onUpdate)
							.font(.subheadline)
							.disabled(isWorking)
					}

					Button(action: onLater) {
						Text("稍后再说")
							.font(.subheadline)
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity)
							.padding(.vertical, 6)
					}
					.buttonStyle(.plain)
					.disabled(isWorking)
				}
				.padding(.horizontal, 20)
				.padding(.top, 16)
				.padding(.bottom, 18)
			}
			.frame(maxWidth: 360)
			.background(
				RoundedRectangle(cornerRadius: 22, style: .continuous)
					.fill(Color(uiColor: .systemBackground))
					.shadow(color: .black.opacity(0.2), radius: 24, y: 10)
			)
			.padding(24)
		}
		.zIndex(50)
	}

	private var displayChangelog: String {
		let text = info.changelog.trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty ? "暂无更新说明" : text
	}
}
