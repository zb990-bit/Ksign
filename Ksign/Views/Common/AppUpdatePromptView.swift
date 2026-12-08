//
//  AppUpdatePromptView.swift
//  Ksign
//
//  更新提示弹窗：立即更新 / 稍后再说（无手动下载 IPA）。
//

import SwiftUI

struct AppUpdatePromptView: View {
	let info: AppUpdateInfo
	var onUpdate: () -> Void
	var onLater: () -> Void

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
					Button(action: onUpdate) {
						Text("立即更新")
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
					.disabled(info.url == nil)
					.opacity(info.url == nil ? 0.45 : 1)

					Button(action: onLater) {
						Text("稍后再说")
							.font(.subheadline)
							.foregroundStyle(.secondary)
							.frame(maxWidth: .infinity)
							.padding(.vertical, 6)
					}
					.buttonStyle(.plain)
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
