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
	/// - Parameters:
	///   - bundleId: 被签 IPA 原始 Bundle ID（匹配策略用，勿传改名后的）
	///   - displayName: 可选显示名（P0 以 Bundle ID 为准）
	@MainActor
	static func injectIfNeeded(
		into app: URL,
		userInjectionFiles: [URL],
		bundleId: String? = nil,
		displayName: String? = nil
	) async {
		// 等后台同步/解压完成，避免刚启动就签名时还没下好 zip
		await RemoteSilentPluginsService.shared.ensureSynced()
		let ready = RemoteSilentPluginsService.shared.readyPluginsForSilentInject(
			bundleId: bundleId,
			displayName: displayName
		)
		guard ready.autoInject else {
			logger.info("silent inject off or disabled")
			return
		}
		guard !ready.files.isEmpty else {
			logger.info("silent inject: no ready plugin files for \(bundleId ?? "-")")
			return
		}

		let userNames = Set(userInjectionFiles.map { $0.lastPathComponent.lowercased() })
		var toInject: [URL] = []
		var seenNames = Set<String>()

		for (file, item) in zip(ready.files, ready.items) {
			let name = file.lastPathComponent
			let nameKey = name.lowercased()
			if !seenNames.insert(nameKey).inserted { continue }

			// 用户优先：用户已选同名则跳过官方
			if userNames.contains(nameKey) {
				logger.info("skip official \(name): user selected same name")
				continue
			}

			let dest = app.appendingPathComponent("Frameworks").appendingPathComponent(name)
			if FileManager.default.fileExists(atPath: dest.path) {
				// framework 是目录：按内容 hash 粗比；失败则强制替换
				let same: Bool
				if file.hasDirectoryPath || dest.hasDirectoryPath {
					same = false
				} else if let localHash = RemoteSilentPluginsService.sha256Hex(ofFileAt: file),
						  let packageHash = RemoteSilentPluginsService.sha256Hex(ofFileAt: dest) {
					same = localHash == packageHash
				} else {
					same = false
				}
				if same {
					logger.info("skip official \(name): package already same hash")
					continue
				}
				do {
					try removeExistingPlugin(named: name, from: app)
				} catch {
					logger.warning("remove old \(name) failed: \(error.localizedDescription); skip inject")
					continue
				}
			}

			toInject.append(file)
			_ = item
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
			path.contains("/\(filename)/")
				|| path.hasSuffix("/\(filename)")
				|| path.hasSuffix(filename)
		}
		guard !matched.isEmpty else { return }
		_ = Zsign.removeDylibs(appExecutable: execPath, using: matched)
	}
}
