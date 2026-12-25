//
//  AppLockOverlay.swift
//  Ksign
//
//  到期、拉黑、安全拦截共用的全屏提示。退出由 AppLockWindow 调度。
//

import SwiftUI

struct AppLockOverlay: View {
	let notice: AppLockNotice
	@State private var remaining: Int = 0

	var body: some View {
		ZStack {
			Color.black
				.ignoresSafeArea()

			VStack(spacing: 16) {
				Image(systemName: "exclamationmark.octagon.fill")
					.font(.system(size: 54, weight: .semibold))
					.foregroundStyle(Color.red)
					.padding(.bottom, 4)

				Text(notice.title)
					.font(.title2.weight(.bold))
					.foregroundStyle(.white)
					.multilineTextAlignment(.center)

				Text(notice.message)
					.font(.body)
					.foregroundStyle(Color.white.opacity(0.72))
					.multilineTextAlignment(.center)
					.fixedSize(horizontal: false, vertical: true)

				if !notice.details.isEmpty {
					detailCard
				}

				Text(remaining > 0 ? "\(remaining) 秒后自动退出" : "正在退出…")
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(Color.white.opacity(0.9))
					.padding(.top, 8)
			}
			.padding(.horizontal, 28)
			.frame(maxWidth: 420)
		}
		.allowsHitTesting(true)
		.task(id: notice) {
			await runCountdown()
		}
	}

	private var detailCard: some View {
		VStack(alignment: .leading, spacing: 0) {
			HStack(spacing: 8) {
				Image(systemName: "checkmark.shield.fill")
					.font(.system(size: 13, weight: .semibold))
					.foregroundStyle(Color.red.opacity(0.9))
				Text("已拦截项目（\(notice.details.count)）")
					.font(.subheadline.weight(.semibold))
					.foregroundStyle(Color.white.opacity(0.82))
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 12)

			ForEach(Array(notice.details.enumerated()), id: \.offset) { _, item in
				Divider()
					.background(Color.white.opacity(0.08))
				HStack(spacing: 8) {
					Circle()
						.fill(Color.red.opacity(0.9))
						.frame(width: 6, height: 6)
					Text(item)
						.font(.subheadline)
						.foregroundStyle(Color.white.opacity(0.88))
						.lineLimit(2)
					Spacer(minLength: 0)
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 11)
			}
		}
		.background(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.fill(Color.white.opacity(0.06))
		)
		.overlay(
			RoundedRectangle(cornerRadius: 16, style: .continuous)
				.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
		)
		.padding(.top, 8)
	}

	@MainActor
	private func runCountdown() async {
		let seconds = notice.displaySeconds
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
	}
}
