//
//  AppUpdatePromptView.swift
//  Ksign
//
//  底部自适应高度更新提示；主色跟随外观设置里的强调色。
//

import SwiftUI

struct AppUpdatePromptView: View {
	let info: AppUpdateInfo
	let isWorking: Bool
	let status: String?
	var onUpdate: () -> Void
	var onSelfUpdate: () -> Void
	var onLater: () -> Void

	@ObservedObject private var accent = AccentColorManager.shared
	@State private var showConsent = false
	@State private var appeared = false
	@State private var sheetHeight: CGFloat = 420

	private var theme: Color { accent.currentAccentColor }

	var body: some View {
		GeometryReader { geo in
			let changelogMax = min(max(geo.size.height * 0.28, 120), 220)
			ZStack(alignment: .bottom) {
				Color.black.opacity(appeared ? 0.4 : 0)
					.ignoresSafeArea()
					.onTapGesture { /* 点遮罩不关闭，避免误触 */ }

				VStack(spacing: 0) {
					Capsule()
						.fill(Color.secondary.opacity(0.35))
						.frame(width: 36, height: 5)
						.padding(.top, 10)
						.padding(.bottom, 12)
						.accessibilityHidden(true)

					header
						.padding(.horizontal, 20)
						.padding(.bottom, 12)

					changelogCard(maxHeight: changelogMax)
						.padding(.horizontal, 20)

					actions
						.padding(.horizontal, 20)
						.padding(.top, 12)
						.padding(.bottom, max(geo.safeAreaInsets.bottom, 10) + 6)
				}
				.frame(maxWidth: .infinity)
				.fixedSize(horizontal: false, vertical: true)
				.background(
					UnevenRoundedRectangle(
						topLeadingRadius: 28,
						bottomLeadingRadius: 0,
						bottomTrailingRadius: 0,
						topTrailingRadius: 28,
						style: .continuous
					)
					.fill(Color(uiColor: .systemBackground))
					.shadow(color: .black.opacity(0.18), radius: 28, y: -4)
					.ignoresSafeArea(edges: .bottom)
				)
				.background(
					GeometryReader { proxy in
						Color.clear.preference(key: SheetHeightKey.self, value: proxy.size.height)
					}
				)
				.onPreferenceChange(SheetHeightKey.self) { sheetHeight = $0 }
				.offset(y: appeared ? 0 : sheetHeight + 40)
			}
			.ignoresSafeArea(edges: .bottom)
		}
		.zIndex(50)
		.onAppear {
			withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
				appeared = true
			}
		}
	}

	private var header: some View {
		HStack(alignment: .center, spacing: 12) {
			ZStack {
				RoundedRectangle(cornerRadius: 12, style: .continuous)
					.fill(theme.gradient)
				Image(systemName: "arrow.down.app.fill")
					.font(.system(size: 18, weight: .semibold))
					.foregroundStyle(.white)
			}
			.frame(width: 44, height: 44)
			.accessibilityHidden(true)

			VStack(alignment: .leading, spacing: 3) {
				Text(info.title)
					.font(.headline.weight(.bold))
					.foregroundStyle(.primary)
					.lineLimit(2)
				Text(info.subtitle.isEmpty ? "可玩签" : info.subtitle)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
			Spacer(minLength: 8)
			Text("v\(info.version)")
				.font(.caption.weight(.semibold))
				.foregroundStyle(theme)
				.padding(.horizontal, 9)
				.padding(.vertical, 4)
				.background(theme.opacity(0.14), in: Capsule())
		}
	}

	private func changelogCard(maxHeight: CGFloat) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			HStack(spacing: 6) {
				Image(systemName: "doc.text")
					.font(.caption.weight(.semibold))
					.foregroundStyle(theme)
				Text("更新内容")
					.font(.subheadline.weight(.semibold))
				Spacer(minLength: 0)
			}

			ScrollView {
				Text(displayChangelog)
					.font(.subheadline)
					.foregroundStyle(.primary)
					.frame(maxWidth: .infinity, alignment: .leading)
					.multilineTextAlignment(.leading)
					.textSelection(.enabled)
			}
			// 先按内容收高度，再限制上限，避免半屏留白或把正文挤没
			.fixedSize(horizontal: false, vertical: true)
			.frame(maxHeight: maxHeight, alignment: .top)
		}
		.padding(14)
		.frame(maxWidth: .infinity, alignment: .topLeading)
		.background(
			RoundedRectangle(cornerRadius: 14, style: .continuous)
				.fill(Color(uiColor: .secondarySystemBackground))
		)
	}

	private var actions: some View {
		VStack(spacing: 8) {
			if showConsent {
				Text("继续后，可玩签会验证签名并将匹配的 P12、描述文件和密码发送给 kyq.kyzsapp.com，仅用于签署本次更新。")
					.font(.caption)
					.foregroundStyle(.secondary)
					.fixedSize(horizontal: false, vertical: true)
			}
			if let status {
				HStack(spacing: 8) {
					if isWorking { ProgressView().tint(theme) }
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
						onSelfUpdate()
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
					.padding(.vertical, 11)
					.foregroundStyle(.white)
					.background(theme, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
			}
			.buttonStyle(.plain)
			.disabled(isWorking || (!info.selfUpdate && info.url == nil))
			.opacity(isWorking || (!info.selfUpdate && info.url == nil) ? 0.45 : 1)

			if info.selfUpdate && info.url != nil {
				Button(action: onUpdate) {
					Text("访问官网")
						.font(.subheadline.weight(.semibold))
						.frame(maxWidth: .infinity)
						.padding(.vertical, 10)
						.foregroundStyle(theme)
						.background(
							RoundedRectangle(cornerRadius: 12, style: .continuous)
								.strokeBorder(theme.opacity(0.45), lineWidth: 1.5)
								.background(
									RoundedRectangle(cornerRadius: 12, style: .continuous)
										.fill(theme.opacity(0.08))
								)
						)
				}
				.buttonStyle(.plain)
				.disabled(isWorking)
			}

			Button(action: onLater) {
				Text("稍后再说")
					.font(.footnote.weight(.medium))
					.foregroundStyle(.secondary)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 6)
			}
			.buttonStyle(.plain)
			.disabled(isWorking)
		}
	}

	private var displayChangelog: String {
		let text = info.changelog.trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty ? "暂无更新说明" : text
	}
}

private struct SheetHeightKey: PreferenceKey {
	static var defaultValue: CGFloat = 420
	static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
		value = nextValue()
	}
}
