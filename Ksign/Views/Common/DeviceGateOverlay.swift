//
//  DeviceGateOverlay.swift
//  Ksign
//
//  到期 / 拉黑全屏遮罩：只负责展示文案与倒计时；真正退出由 DeviceGateLockWindow 调度。
//

import SwiftUI

struct DeviceGateOverlay: View {
	let result: DeviceGateResult
	/// 兼容旧路径：仅当独立 Window 未接管时才由本视图 exit
	var ownsExit: Bool = false
	@State private var remaining: Int = 0

	var body: some View {
		ZStack {
			Color.black.opacity(0.78)
				.ignoresSafeArea()

			VStack(spacing: 18) {
				Image(systemName: result.status == .blacklisted ? "hand.raised.fill" : "clock.badge.exclamationmark")
					.font(.system(size: 42, weight: .semibold))
					.foregroundStyle(result.status == .blacklisted ? Color.red : Color.orange)

				Text(displayTitle)
					.font(.title3.weight(.bold))
					.foregroundStyle(.primary)
					.multilineTextAlignment(.center)

				Text(displayMessage)
					.font(.body)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.fixedSize(horizontal: false, vertical: true)

				Text(remaining > 0 ? "\(remaining) 秒后自动退出" : "正在退出…")
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(.primary)
					.padding(.top, 6)
			}
			.padding(28)
			.frame(maxWidth: 340)
			.background(
				RoundedRectangle(cornerRadius: 20, style: .continuous)
					.fill(Color(uiColor: .systemBackground))
					.shadow(color: .black.opacity(0.25), radius: 24, y: 10)
			)
			.padding(24)
		}
		.allowsHitTesting(true)
		.zIndex(999)
		.task(id: result) {
			await runCountdown()
		}
	}

	private var displaySeconds: Int {
		DeviceGateLockWindow.displaySeconds(for: result)
	}

	private var displayTitle: String {
		let t = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
		if !t.isEmpty { return t }
		return result.status == .blacklisted ? "设备已被限制" : "使用期限已到"
	}

	private var displayMessage: String {
		let m = result.message.trimmingCharacters(in: .whitespacesAndNewlines)
		if !m.isEmpty { return m }
		return result.status == .blacklisted
			? "当前设备已被拉黑，无法继续使用本应用。"
			: "到期提醒，请联系客服续期后再使用。"
	}

	@MainActor
	private func runCountdown() async {
		let seconds = displaySeconds
		remaining = seconds
		await Task.yield()

		for value in stride(from: seconds, through: 1, by: -1) {
			remaining = value
			do {
				try await Task.sleep(nanoseconds: 1_000_000_000)
			} catch {
				return
			}
			if Task.isCancelled { return }
		}

		remaining = 0
		if ownsExit {
			try? await Task.sleep(nanoseconds: 250_000_000)
			if Task.isCancelled { return }
			exit(0)
		}
	}
}
