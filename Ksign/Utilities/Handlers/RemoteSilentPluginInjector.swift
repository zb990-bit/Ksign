//
//  RemoteSilentPluginInjector.swift
//  Ksign
//
//  签名时静默注入 i 站默认插件：用户优先、包内同名校验/换新、失败忽略。
//

import Foundation
import Zsign
import OSLog

enum RemoteSilentPluginInjector {
	private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Ksign", category: "RemoteSilentInject")

	/// 在用户插件注入之后调用；失败只记日志，不抛错。
	@MainActor
	static func injectIfNeeded(into app: URL, userInjectionFiles: [URL]) async {
		let ready = RemoteSilentPluginsService.shared.readyPluginsForSilentInject()
		guard ready.autoInject, !ready.files.isEmpty else { return }

		let userNames = Set(userInjectionFiles.map { $0.lastPathComponent.lowercased() })
		var toInject: [URL] = []

		for (file, item) in zip(ready.files, ready.items) {
			let name = file.lastPathComponent
			let nameKey = name.lowercased()

			// 用户优先：用户已选同名则跳过官方
			if userNames.contains(nameKey) {
				logger.info("skip official \(name): user selected same name")
				continue
			}

			let dest = app.appendingPathComponent("Frameworks").appendingPathComponent(name)
			if FileManager.default.fileExists(atPath: dest.path) {
				let localHash = RemoteSilentPluginsService.sha256Hex(ofFileAt: file)
				let packageHash = RemoteSilentPluginsService.sha256Hex(ofFileAt: dest)
				if let localHash, let packageHash, localHash == packageHash {
					logger.info("skip official \(name): package already same hash")
					continue
				}
				// 需更新：先移除包内文件 + 加载路径，再注入新文件
				do {
					try removeExistingPlugin(named: name, from: app)
				} catch {
					logger.warning("remove old \(name) failed: \(error.localizedDescription); skip inject")
					continue
				}
			}

			toInject.append(file)
			_ = item // keep pairing explicit
		}

		guard !toInject.isEmpty else { return }

		var options = OptionsManager.shared.options
		options.injectionFiles = toInject
		options.injectPath = .executable_path
		options.injectFolder = .frameworks
		options.injectIntoExtensions = false
		options.experiment_replaceSubstrateWithEllekit = false

		do {
			let handler = TweakHandler(app: app, with: toInject, options: options)
			try await handler.getInputFiles()
			logger.info("silent injected \(toInject.count) official plugin(s)")
		} catch {
			logger.warning("silent inject failed: \(error.localizedDescription); continue signing")
		}
	}

	/// 删除 Frameworks 下同名文件，并移除主程序中指向它的 load 路径。
	private static func removeExistingPlugin(named filename: String, from app: URL) throws {
		let dest = app.appendingPathComponent("Frameworks").appendingPathComponent(filename)
		if FileManager.default.fileExists(atPath: dest.path) {
			try FileManager.default.removeItem(at: dest)
		}

		guard let execName = Bundle(url: app)?.executableURL?.lastPathComponent else { return }
		let execPath = app.appendingPathComponent(execName).path
		let all = Zsign.listDylibs(appExecutable: execPath).map { $0 as String }
		let matched = all.filter { path in
			path.hasSuffix("/\(filename)") || path.hasSuffix(filename)
		}
		guard !matched.isEmpty else { return }
		_ = Zsign.removeDylibs(appExecutable: execPath, using: matched)
	}
}
