//
//  BulkInstallSerializer.swift
//  Ksign
//
//  Ensures bulk Server/IDevice installs run one-at-a-time.
//  Parallel itms installs commonly leave installd stuck at ~50% until reboot.
//

import Foundation

actor BulkInstallSerializer {
	static let shared = BulkInstallSerializer()

	private var isBusy = false
	private var waiters: [Waiter] = []

	private struct Waiter {
		let id: UUID
		let continuation: CheckedContinuation<Bool, Never>
	}

	/// Returns `true` when this caller owns the install slot.
	/// Returns `false` if the wait was cancelled before acquiring.
	func acquire() async -> Bool {
		if !isBusy {
			isBusy = true
			return true
		}

		let id = UUID()
		return await withTaskCancellationHandler {
			await withCheckedContinuation { continuation in
				waiters.append(Waiter(id: id, continuation: continuation))
			}
		} onCancel: {
			Task { await self.cancelWait(id: id) }
		}
	}

	func release() {
		guard isBusy else { return }
		if waiters.isEmpty {
			isBusy = false
			return
		}
		let next = waiters.removeFirst()
		next.continuation.resume(returning: true)
	}

	private func cancelWait(id: UUID) {
		guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
		let waiter = waiters.remove(at: index)
		waiter.continuation.resume(returning: false)
	}
}

/// MainActor-friendly one-shot slot so each bulk row acquires/releases at most once.
@MainActor
final class BulkInstallSlot {
	private var holding = false

	func acquire() async -> Bool {
		guard !holding else { return true }
		let got = await BulkInstallSerializer.shared.acquire()
		if got {
			holding = true
		}
		return got
	}

	func release() {
		guard holding else { return }
		holding = false
		Task { await BulkInstallSerializer.shared.release() }
	}
}
