//
//  AppLockNotice.swift
//  Ksign
//
//  到期、拉黑、安全拦截共用的提示数据。
//

import Foundation

enum AppLockKind: String, Equatable {
	case expired
	case blacklisted
	case security
}

struct AppLockNotice: Equatable {
	var kind: AppLockKind
	var title: String
	var message: String
	var details: [String]
	var exitAfter: Int

	var displaySeconds: Int {
		let floor: Int
		switch kind {
		case .expired:
			floor = 10
		case .blacklisted, .security:
			floor = 8
		}
		let raw = exitAfter > 0 ? exitAfter : floor
		return max(raw, floor)
	}
}

extension DeviceGateResult {
	var lockNotice: AppLockNotice {
		let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
		let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
		if status == .blacklisted {
			return AppLockNotice(
				kind: .blacklisted,
				title: trimmedTitle.isEmpty ? "设备已被限制" : trimmedTitle,
				message: trimmedMessage.isEmpty ? "当前设备已被拉黑，无法继续使用本应用。" : trimmedMessage,
				details: [],
				exitAfter: exitAfter
			)
		}
		return AppLockNotice(
			kind: .expired,
			title: trimmedTitle.isEmpty ? "使用期限已到" : trimmedTitle,
			message: trimmedMessage.isEmpty ? "到期提醒，请联系客服续期后再使用。" : trimmedMessage,
			details: [],
			exitAfter: exitAfter
		)
	}
}
