//
//  InstallProgressView.swift
//  Feather
//
//  Created by samara on 23.04.2025.
//

import SwiftUI
import UIKit
import IDeviceSwift

struct InstallProgressView: View {
	@State private var _isPulsing = false
	@State private var _startedAt = Date()
	@State private var _frozenElapsed: String?
	
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	/// 批量安装：只保留小进度条 + 横排小按钮，避免窄列竖排错位
	var compact: Bool = false
	
	var body: some View {
		Group {
			if compact {
				_compactBody
			} else {
				_fullBody
			}
		}
		.animation(.default, value: viewModel.isCompleted)
		.onAppear {
			_startedAt = Date()
			if viewModel.isCompleted {
				_freezeElapsed()
			}
		}
		.onChange(of: viewModel.isCompleted) { done in
			if done { _freezeElapsed() }
		}
	}
	
	// MARK: - Compact (批量安装)
	@ViewBuilder
	private var _compactBody: some View {
		VStack(spacing: 8) {
			// 传真实 size；批量约 60，避免裁切又不显得过小
			_appIcon(size: 60)
				.opacity(_isPulsing && !viewModel.isCompleted ? 0.78 : 1.0)
				.animation(
					viewModel.isCompleted
						? .default
						: .easeInOut(duration: 1.0).repeatForever(autoreverses: true),
					value: _isPulsing
				)
				.onAppear { _isPulsing = true }
			
			Text(app.name ?? .localized("Unknown"))
				.font(.caption.weight(.semibold))
				.foregroundStyle(.primary)
				.lineLimit(1)
				.minimumScaleFactor(0.75)
				.multilineTextAlignment(.center)
				.frame(width: 78, height: 18, alignment: .center)
			
			ProgressView(value: min(max(viewModel.overallProgress, 0), 1))
				.progressViewStyle(.linear)
				.tint(Color.accentColor)
				.frame(width: 68, height: 3)
			
			Group {
				if viewModel.isCompleted, let id = app.identifier, !id.isEmpty {
					Button {
						UIApplication.openApp(with: id)
					} label: {
						Text(.localized("Open"))
							.font(.system(size: 11, weight: .semibold))
							.lineLimit(1)
							.fixedSize(horizontal: true, vertical: false)
							.padding(.horizontal, 8)
							.padding(.vertical, 4)
					}
					.buttonStyle(.borderedProminent)
					.controlSize(.mini)
					.fixedSize()
				} else {
					Text("\(Int((min(max(viewModel.overallProgress, 0), 1) * 100).rounded()))%")
						.font(.system(size: 10, weight: .medium).monospacedDigit())
						.foregroundStyle(.secondary)
						.lineLimit(1)
						.frame(height: 22)
				}
			}
			.frame(height: 26)
		}
		.frame(width: 88, alignment: .top)
	}
	
	// MARK: - Full (单应用安装)
	@ViewBuilder
	private var _fullBody: some View {
		VStack(spacing: 12) {
			// 原先 54×0.81≈44 视觉过小；改为 72，脉冲只轻微缩放
			_appIcon(size: 72)
				.scaleEffect(_isPulsing && !viewModel.isCompleted ? 0.96 : 0.92)
				.animation(
					viewModel.isCompleted
						? .default
						: .easeInOut(duration: 1.0).repeatForever(autoreverses: true),
					value: _isPulsing
				)
				.onAppear { _isPulsing = true }
			
			Text(app.name ?? .localized("Unknown"))
				.font(.headline)
				.foregroundStyle(.primary)
				.lineLimit(1)
				.multilineTextAlignment(.center)
				.frame(maxWidth: .infinity)
				.padding(.horizontal, 16)
			
			_progressSection
				.padding(.horizontal, 28)
				.padding(.top, 4)
			
			if viewModel.isCompleted, let id = app.identifier, !id.isEmpty {
				Button {
					UIApplication.openApp(with: id)
				} label: {
					HStack(spacing: 4) {
						Image(systemName: "arrow.up.forward.app.fill")
							.font(.system(size: 11, weight: .semibold))
						Text(.localized("Open"))
							.font(.caption.weight(.semibold))
							.lineLimit(1)
							.fixedSize(horizontal: true, vertical: false)
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 6)
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.mini)
				.fixedSize()
				.padding(.top, 4)
				.transition(.opacity.combined(with: .scale(scale: 0.96)))
			}
		}
		.frame(maxWidth: .infinity)
	}
	
	@ViewBuilder
	private var _progressSection: some View {
		VStack(spacing: 6) {
			ProgressView(value: min(max(viewModel.overallProgress, 0), 1))
				.progressViewStyle(.linear)
				.tint(Color.accentColor)
				.animation(.default, value: viewModel.overallProgress)
			
			HStack {
				Group {
					if let frozen = _frozenElapsed {
						Text("用时 \(frozen)")
					} else {
						TimelineView(.periodic(from: .now, by: 1)) { context in
							Text("用时 \(_elapsedString(from: _startedAt, to: context.date))")
						}
					}
				}
				.font(.caption.monospacedDigit())
				.foregroundStyle(.secondary)
				.lineLimit(1)
				
				Spacer()
				
				Text("\(Int((min(max(viewModel.overallProgress, 0), 1) * 100).rounded()))%")
					.font(.caption.weight(.semibold).monospacedDigit())
					.foregroundStyle(.secondary)
					.lineLimit(1)
			}
		}
	}
	
	@ViewBuilder
	private func _appIcon(size: CGFloat) -> some View {
		ZStack {
			FRAppIconView(app: app, size: size)
				.opacity(0.2)
				.foregroundStyle(Color.black)
			
			FRAppIconView(app: app, size: size)
				.mask(
					ZStack {
						Circle().strokeBorder(Color.white, lineWidth: compact ? 3.0 : 4.5)
						PieShape(progress: viewModel.overallProgress)
							.scaleEffect(viewModel.isCompleted ? 2.2 : 1)
							.animation(.default, value: viewModel.isCompleted)
					}
				)
				.animation(.default, value: viewModel.overallProgress)
		}
		.frame(width: size, height: size)
		.accessibilityHidden(true)
	}
	
	private func _freezeElapsed() {
		guard _frozenElapsed == nil else { return }
		_frozenElapsed = _elapsedString(from: _startedAt, to: Date())
	}
	
	private func _elapsedString(from start: Date, to now: Date) -> String {
		let seconds = max(0, Int(now.timeIntervalSince(start)))
		let m = seconds / 60
		let s = seconds % 60
		return String(format: "%02d:%02d", m, s)
	}
	
	struct PieShape: Shape {
		var progress: Double
		
		func path(in rect: CGRect) -> Path {
			var path = Path()
			let center = CGPoint(x: rect.midX, y: rect.midY)
			let radius = min(rect.width, rect.height) / 2
			let startAngle = Angle(degrees: -90)
			let endAngle = Angle(degrees: -90 + progress * 360)
			
			path.move(to: center)
			path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
			path.closeSubpath()
			
			return path
		}
		
		var animatableData: Double {
			get { progress }
			set { progress = newValue }
		}
	}
}
