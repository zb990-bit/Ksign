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
	
	var body: some View {
		VStack(spacing: 12) {
			_appIcon()
				.scaleEffect(_isPulsing && !viewModel.isCompleted ? 0.85 : 0.81)
				.animation(
					viewModel.isCompleted
						? .smooth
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
					}
					.padding(.horizontal, 14)
					.padding(.vertical, 6)
				}
				.buttonStyle(.borderedProminent)
				.controlSize(.mini)
				.padding(.top, 4)
				.transition(.opacity.combined(with: .scale(scale: 0.96)))
			}
		}
		.frame(maxWidth: .infinity)
		.animation(.smooth, value: viewModel.isCompleted)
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
	
	@ViewBuilder
	private var _progressSection: some View {
		VStack(spacing: 6) {
			ProgressView(value: min(max(viewModel.overallProgress, 0), 1))
				.progressViewStyle(.linear)
				.tint(Color.accentColor)
				.animation(.smooth, value: viewModel.overallProgress)
			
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
				
				Spacer()
				
				Text("\(Int((min(max(viewModel.overallProgress, 0), 1) * 100).rounded()))%")
					.font(.caption.weight(.semibold).monospacedDigit())
					.foregroundStyle(.secondary)
			}
		}
	}
	
	@ViewBuilder
	private func _appIcon() -> some View {
		ZStack {
			FRAppIconView(app: app)
				.opacity(0.2)
				.frame(width: 54, height: 54)
				.foregroundStyle(Color.black)
			
			FRAppIconView(app: app)
				.frame(width: 54, height: 54)
				.mask(
					ZStack {
						Circle().strokeBorder(Color.white, lineWidth: 4.5)
						PieShape(progress: viewModel.overallProgress)
							.scaleEffect(viewModel.isCompleted ? 2.2 : 1)
							.animation(.smooth, value: viewModel.isCompleted)
					}
				)
				.animation(.smooth, value: viewModel.overallProgress)
		}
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
