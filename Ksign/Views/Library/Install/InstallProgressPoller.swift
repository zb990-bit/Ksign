//
//  InstallProgressPoller.swift
//  Ksign
//
//  Shared install-progress polling for Server installs.
//  Avoids hammering installd and false "completed" that tears down the local server.
//

import Foundation
import IDeviceSwift
import OSLog
import UIKit

enum InstallProgressPoller {
	/// 300ms keeps us off installd's back; 1ms was the real hazard.
	private static let intervalNanoseconds: UInt64 = 300_000_000
	/// Idle reads after real progress before treating install as finished.
	private static let doneStreakNeeded = 3
	private static let minPeakRawForCompletion = 0.25
	private static let highPeakRaw = 0.85
	private static let highPeakDoneStreakNeeded = 2
	/// ~6s of mute progress API after .installing → ask "is it installed?"
	private static let muteFallbackPolls = 20
	/// ~90s hard UI fallback if the device already has the app.
	private static let uiTimeoutPolls = 300

	@discardableResult
	static func start(
		bundleID: String,
		viewModel: InstallerStatusViewModel
	) -> Task<Void, Never> {
		Task.detached(priority: .utility) {
			let wasInstalledAtStart = await MainActor.run {
				UIApplication.isAppInstalled(bundleID: bundleID)
			}

			var hasStarted = false
			var peakRaw = 0.0
			var doneStreak = 0
			var mutePolls = 0
			var totalPolls = 0

			while !Task.isCancelled {
				totalPolls += 1

				// Low-frequency sync read: reliable values, tiny installd load.
				let rawOptional = await MainActor.run {
					UIApplication.installProgress(for: bundleID, makeSynchronous: true)
				}

				if let raw = rawOptional {
					mutePolls = 0
					if raw > 0 {
						hasStarted = true
						peakRaw = max(peakRaw, raw)
						doneStreak = 0

						let progress = normalize(raw)
						await MainActor.run {
							if progress > viewModel.installProgress {
								viewModel.installProgress = progress
							}
						}
						Logger.misc.info(
							"Install progress for \(bundleID): \(progress) - raw \(raw) - peak \(peakRaw)"
						)
					} else if hasStarted {
						doneStreak += 1
					}
				} else {
					mutePolls += 1
					if hasStarted {
						doneStreak += 1
					}
				}

				// Primary: progress API saw real work, then went idle.
				let finishedByProgress =
					hasStarted
					&& (
						(peakRaw >= highPeakRaw && doneStreak >= highPeakDoneStreakNeeded)
						|| (peakRaw >= minPeakRawForCompletion && doneStreak >= doneStreakNeeded)
						|| (doneStreak >= doneStreakNeeded * 2)
					)

				if finishedByProgress {
					await markCompleted(viewModel: viewModel)
					break
				}

				// Fallback: progress API silent, but app appeared (fresh install).
				// Do NOT use this alone for updates — app was already installed.
				if !hasStarted,
				   !wasInstalledAtStart,
				   mutePolls >= muteFallbackPolls {
					let installedNow = await MainActor.run {
						UIApplication.isAppInstalled(bundleID: bundleID)
					}
					if installedNow {
						await markCompleted(viewModel: viewModel)
						break
					}
				}

				// Update fallback: saw progress, then idle long enough, still installed.
				if hasStarted,
				   doneStreak >= doneStreakNeeded,
				   peakRaw >= minPeakRawForCompletion {
					let installedNow = await MainActor.run {
						UIApplication.isAppInstalled(bundleID: bundleID)
					}
					if installedNow {
						await markCompleted(viewModel: viewModel)
						break
					}
				}

				// Last resort for UI only — server/audio still live until sheet closes.
				if totalPolls >= uiTimeoutPolls {
					let installedNow = await MainActor.run {
						UIApplication.isAppInstalled(bundleID: bundleID)
					}
					if installedNow {
						await markCompleted(viewModel: viewModel)
						break
					}
				}

				try? await Task.sleep(nanoseconds: intervalNanoseconds)
			}
		}
	}

	private static func markCompleted(viewModel: InstallerStatusViewModel) async {
		await MainActor.run {
			viewModel.installProgress = 1.0
			if case .completed = viewModel.status { return }
			viewModel.status = .completed(.success(()))
		}
	}

	/// Same mapping as before: system raw ~0.6…0.9 → UI install slice 0…1.
	private static func normalize(_ rawProgress: Double) -> Double {
		min(1.0, max(0.0, (rawProgress - 0.6) / 0.3))
	}
}
