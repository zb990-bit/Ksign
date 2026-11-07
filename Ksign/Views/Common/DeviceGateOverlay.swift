//
//  DeviceGateOverlay.swift
//  Ksign
//
//  到期 / 拉黑全屏遮罩：禁止操作，倒计时后退出。
//

import SwiftUI

struct DeviceGateOverlay: View {
	let result: DeviceGateResult
	@State private var remaining: Int = 0

	var body: some View {
		ZStack {
			Color.black.opacity(0.55)
				.ignoresSafeArea()
			VStack(spacing: 16) {
				Image(systemName: result.status == .blacklisted ? "hand.raised.fill" : "clock.badge.exclamationmark")
					.font(.system(size: 36, weight: .semibold))
					.foregroundStyle(.orange)
				Text(displayTitle)
					.font(.title3.weight(.bold))
					.multilineTextAlignment(.center)
				Text(displayMessage)
					.font(.body)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
				if remaining > 0 {
					Text("\(remaining) 秒后自动退出")
						.font(.subheadline.weight(.semibold))
						.foregroundStyle(.primary)
						.padding(.top, 4)
				}
			}
			.padding(24)
			.frame(maxWidth: 320)
			.background(
				RoundedRectangle(cornerRadius: 18, style: .continuous)
					.fill(Color(uiColor: .systemBackground))
			)
			.padding(24)
		}
		.allowsHitTesting(true)
		.onAppear {
			remaining = max(1, result.exitAfter > 0 ? result.exitAfter : defaultSeconds)
			tick()
		}
	}

	private var defaultSeconds: Int {
		result.status == .blacklisted ? 5 : 10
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

	private func tick() {
		guard remaining > 0 else {
			exit(0)
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
			remaining -= 1
			tick()
		}
	}
}
