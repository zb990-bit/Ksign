//
//  FeatherApp.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import Nuke
import OSLog
import IDeviceSwift

@main
struct FeatherApp: App {
	@UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
	let heartbeat = HeartbeatManager.shared
	@StateObject var accentColorManager = AccentColorManager.shared
    @StateObject var extractManager = ExtractManager.shared
	@StateObject var logsManager = LogsManager.shared
	@StateObject private var deviceGate = DeviceGateService.shared
	@StateObject private var appUpdate = AppUpdateService.shared
	@State private var _showLaunchSplash = true
	let storage = Storage.shared

	var body: some Scene {
		WindowGroup {
			ZStack {
				if !storage.isStoreAvailable {
					VStack(spacing: 12) {
						Text("无法读取本地资料库").font(.headline)
						Text("原有数据库和文件已保留。请勿卸载可玩签；关闭后重试，或联系支持恢复。")
							.multilineTextAlignment(.center)
							.foregroundStyle(.secondary)
					}
					.padding(28)
				} else {
				VStack {
					ExtractHeaderView(extractManager: extractManager)
						.transition(.move(edge: .top).combined(with: .opacity))
					VariedTabbarView()
						.environment(\.managedObjectContext, storage.context)
						.onOpenURL(perform: _handleURL)
						.transition(.move(edge: .top).combined(with: .opacity))
				}
				.animation(.default, value: extractManager.extractItems.description)
				.disabled(deviceGate.blockResult != nil)
				.allowsHitTesting(deviceGate.blockResult == nil)

				if _showLaunchSplash {
					LaunchSplashView()
						.transition(.opacity)
						.zIndex(1)
				}

				// 门禁弹窗改由 DeviceGateLockWindow（独立 UIWindow）展示，避免被闪屏/导航层级盖住或 SwiftUI 取消任务

				if deviceGate.blockResult == nil, let update = appUpdate.pending {
					AppUpdatePromptView(
						info: update,
						hasCredential: appUpdate.hasSelfUpdateCredential,
						isWorking: appUpdate.isSelfUpdating,
						status: appUpdate.selfUpdateMessage,
						onUpdate: { appUpdate.openUpdate() },
						onSelfUpdate: { appUpdate.beginSelfUpdate(credential: $0) },
						onLater: { appUpdate.dismissLater() }
					)
					.id(update.version + "+" + (update.build ?? ""))
					.transition(.opacity)
					.zIndex(40)
				}
				}
			}
			.animation(.easeOut(duration: 0.25), value: _showLaunchSplash)
			.animation(.easeOut(duration: 0.2), value: appUpdate.pending)
			.alert("可玩签已更新", isPresented: Binding(
				get: { appUpdate.completedSelfUpdate != nil },
				set: { if !$0 { appUpdate.dismissCompletedSelfUpdate() } }
			)) {
				Button("好") { appUpdate.dismissCompletedSelfUpdate() }
			} message: {
				Text("已启动版本 \(appUpdate.completedSelfUpdate ?? "")，本地资料库已成功打开。")
			}
			.onReceive(accentColorManager.objectWillChange) { _ in
				accentColorManager.updateGlobalTintColor()
			}
			.onAppear {
				guard storage.isStoreAvailable else { return }
				accentColorManager.updateGlobalTintColor()
				if logsManager.isCapturing { logsManager.startCapture() }
				deviceGate.checkOnLaunch()
				appUpdate.checkOnLaunch()
				// Share Extension 写入 App Group 后，主 App 冷启动/回前台都扫一遍
				_ = SharedInboxImporter.importPending(showAlert: true)
				if let block = deviceGate.blockResult {
					DeviceGateLockWindow.present(block)
				}
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
					// 拦截时保留闪屏垫底；独立 Window 盖在最上层展示公告
					if deviceGate.blockResult == nil {
						_showLaunchSplash = false
					}
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
				guard storage.isStoreAvailable else { return }
				_ = SharedInboxImporter.importPending(showAlert: true)
			}
			.onChange(of: deviceGate.blockResult) { block in
				if let block {
					DeviceGateLockWindow.present(block)
				} else {
					_showLaunchSplash = false
					DeviceGateLockWindow.dismiss()
				}
			}
		}
	}
	
	private func _handleURL(_ url: URL) {
		let scheme = (url.scheme ?? "").lowercased()
		// 自有协议 + 兼容轻松签：PlayableSign / ksign / esign
		if scheme == "playablesign" || scheme == "ksign" || scheme == "esign" {
			// playablesign://udid-done?udid=… — return from HTTPS profile install
			let host = (url.host ?? "").lowercased()
			if host == "udid-done" || url.path.lowercased().contains("udid-done") {
				UDIDCaptureService.shared.handleDoneURL(url)
				return
			}
			
			// playablesign://import-shared — Share Extension 写入 App Group 后唤起
			if host == "import-shared" || url.path.lowercased().contains("import-shared") {
				_ = SharedInboxImporter.importPending(showAlert: true)
				return
			}

			// PlayableSign://addsource?url=…  /  esign://addsource?url=…
			if let sourceURL = url.queryValue(for: "url"),
			   (url.host?.lowercased() == "addsource"
				|| url.path.lowercased().contains("addsource")) {
				FR.handleSource(sourceURL) { }
				return
			}

			// PlayableSign://install?url=https://.../app.ipa
			let isInstallHost = (url.host?.lowercased() == "install")
				|| url.path.lowercased().hasPrefix("/install")
			if isInstallHost,
			   let installURLString = url.queryValue(for: "url"),
			   let downloadURL = URL(string: installURLString) {
				_ = DownloadManager.shared.startDownload(
					from: downloadURL,
					id: "FeatherManualDownload_\(UUID().uuidString)"
				)
				return
			}

			// PlayableSign://source/https://...
			if let fullPath = url.validatedScheme(after: "/source/") {
				FR.handleSource(fullPath) { }
				return
			}

			// PlayableSign://install/https://...
			if
				let fullPath = url.validatedScheme(after: "/install/"),
				let downloadURL = URL(string: fullPath)
			{
				_ = DownloadManager.shared.startDownload(
					from: downloadURL,
					id: "FeatherManualDownload_\(UUID().uuidString)"
				)
			}
		} else {
			_handleIncomingFile(url)
		}
	}
	
	/// 其他 App「分享到 / 用可玩签打开」进来的本地文件
	private func _handleIncomingFile(_ url: URL) {
		let scoped = url.startAccessingSecurityScopedResource()
		defer {
			if scoped { url.stopAccessingSecurityScopedResource() }
		}
		
		let ext = url.pathExtension.lowercased()
		switch ext {
		case "ipa", "tipa":
			FR.handlePackageFile(url) { _ in }
		case "ksign":
			UIAlertController.showAlertWithOk(
				title: .localized("Error"),
				message: .localized("Ksign certificate file (.ksign) is now unsupported from v1.5.1, please refer to use .p12 and .mobileprovision instead.")
			)
		default:
			_importSharedFileToDocuments(url)
		}
	}
	
	/// 把外部分享的文件拷进 App 文档目录（文件页可见）
	private func _importSharedFileToDocuments(_ url: URL) {
		let fm = FileManager.default
		let docs = URL.documentsDirectory
		try? fm.createDirectoryIfNeeded(at: docs)
		
		var dest = docs.appendingPathComponent(url.lastPathComponent)
		if fm.fileExists(atPath: dest.path) {
			let base = dest.deletingPathExtension().lastPathComponent
			let ext = dest.pathExtension
			var i = 2
			repeat {
				let name = ext.isEmpty ? "\(base)_\(i)" : "\(base)_\(i).\(ext)"
				dest = docs.appendingPathComponent(name)
				i += 1
			} while fm.fileExists(atPath: dest.path)
		}
		
		do {
			// 安全作用域文件需先读入再写，避免跨沙盒 copy 失败
			if fm.isFileFromFileProvider(at: url) || !url.isFileURL {
				let data = try Data(contentsOf: url)
				try data.write(to: dest, options: .atomic)
			} else {
				try fm.copyItem(at: url, to: dest)
			}
			
			let name = dest.lastPathComponent
			DispatchQueue.main.async {
				UIAlertController.showAlertWithOk(
					title: .localized("Success"),
					message: .localized("Imported %@", arguments: name)
				)
			}
		} catch {
			DispatchQueue.main.async {
				UIAlertController.showAlertWithOk(
					title: .localized("Error"),
					message: error.localizedDescription
				)
			}
		}
	}
	
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
		// 反调试 + 完整性巡检（Release）；须尽早启动
		AppRuntimeGuard.start()
        
		_createPipeline()
		guard Storage.shared.isStoreAvailable else { return true }
        _createSourcesDirectory()
		// 分享收件箱由 onAppear / 回前台 / import-shared 统一导入（带弹窗），避免此处静默抢先导致双导入
        
        _clean()
        
		_applyInstallDefaultsIfNeeded()
        _copyServerCertificates()
        _addDefaultCertificates()
        _syncBoundUDIDFromInfoPlist()
		// 从 i.kyzsalist.cn 拉取后台默认软件源并自动添加
		DefaultSourceBootstrap.runIfNeeded()
		// i 站静默默认插件 → 隐藏目录（不进 Tweaks / 注入页）
		RemoteSilentPluginsService.shared.runIfNeeded()
		// 门禁改在主界面 onAppear 触发，确保弹窗能先渲染

#if SERVER
        // fallback just in case xd
        _downloadSSLCertificates()
#endif
        return true
    }

    /// 注册默认值，不改写旧版本中用户已保存的选择。
    private func _applyInstallDefaultsIfNeeded() {
        UserDefaults.standard.register(defaults: [
            "Feather.serverMethod": 2,
            "Feather.ipFix": true,
        ])
    }

    /// 把签包装入的绑定 UDID 同步到 UserDefaults，供设置页展示
    private func _syncBoundUDIDFromInfoPlist() {
        let keys = ["com.yyy.sign.udid", "com.kyq.sign.udid"]
        for key in keys {
            if let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    UserDefaults.standard.set(value, forKey: "kyq.bound.udid")
                    return
                }
            }
        }
        // 兜底：包内明文文件（防止部分签名器改写 Info.plist 丢掉自定义键）
        let fm = FileManager.default
        let fileCandidates: [URL] = [
            Bundle.main.bundleURL.appendingPathComponent("kyq-udid.txt"),
            Bundle.main.url(forResource: "kyq-udid", withExtension: "txt"),
        ].compactMap { $0 }
        for url in fileCandidates where fm.fileExists(atPath: url.path) {
            if let raw = try? String(contentsOf: url, encoding: .utf8) {
                let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    UserDefaults.standard.set(value, forKey: "kyq.bound.udid")
                    return
                }
            }
        }
    }
    
    private func _createPipeline() {
        DataLoader.sharedUrlCache.diskCapacity = 0
        
        let pipeline = ImagePipeline {
            let dataLoader: DataLoader = {
                let config = URLSessionConfiguration.default
                config.urlCache = nil
                return DataLoader(configuration: config)
            }()
            let dataCache = try? DataCache(name: "thewonderofyou.Feather.datacache") // disk cache
            let imageCache = Nuke.ImageCache() // memory cache
            dataCache?.sizeLimit = 500 * 1024 * 1024
            // Keep more store icons in memory so tab switch does not fall back to disk decode flash.
            imageCache.costLimit = 200 * 1024 * 1024
            imageCache.countLimit = 500
            $0.dataCache = dataCache
            $0.imageCache = imageCache
            $0.dataLoader = dataLoader
            $0.dataCachePolicy = .automatic
            $0.isStoringPreviewsInMemoryCache = false
        }
        
        ImagePipeline.shared = pipeline
    }
    
    private func _createSourcesDirectory() {
        let fileManager = FileManager.default
        
        let appDirectory = URL.documentsDirectory.appendingPathComponent("App")
        try? fileManager.createDirectoryIfNeeded(at: appDirectory)
        
        let directories = ["Signed", "Unsigned", "Archives", "Server", "Tweaks"].map {
            appDirectory.appendingPathComponent($0)
        }
        
        for url in directories {
            try? fileManager.createDirectoryIfNeeded(at: url)
        }
    }
    
    private func _clean() {
        let fileManager = FileManager.default
        let tmpDirectory = fileManager.temporaryDirectory
        
        if let files = try? fileManager.contentsOfDirectory(atPath: tmpDirectory.path()) {
            for file in files {
                try? fileManager.removeItem(atPath: tmpDirectory.appendingPathComponent(file).path())
            }
        }
    }
    
    private func _copyServerCertificates() {
        let fileManager = FileManager.default
        let serverDirectory = URL.documentsDirectory.appendingPathComponent("App/Server")
        
        try? fileManager.createDirectoryIfNeeded(at: serverDirectory)
        
        let filesToCopy = ["server.crt", "server.pem", "commonName.txt"]
        
        for fileName in filesToCopy {
            let parts = fileName.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2,
                  let bundleURL = Bundle.main.url(forResource: parts[0], withExtension: parts[1]) else {
                print("File \(fileName) not found in app bundle")
                continue
            }
            
            let destinationURL = serverDirectory.appendingPathComponent(fileName)
            guard !fileManager.fileExists(atPath: destinationURL.path) else { continue }
            
            do {
                try fileManager.copyItem(at: bundleURL, to: destinationURL)
            } catch {
                print("Error copying \(fileName): \(error)")
            }
        }
    }
    
    private func _addDefaultCertificates() {
            guard UserDefaults.standard.bool(forKey: "feather.didImportDefaultCertificates") == false else {
                return
            }

            // Prefer Info.plist resource lookup; fall back to .app root (站点签包装入 signing-assets 时走此路径)
            let candidateURLs: [URL] = [
                Bundle.main.url(forResource: "signing-assets", withExtension: nil),
                Bundle.main.bundleURL.appendingPathComponent("signing-assets"),
            ].compactMap { $0 }

            guard let signingAssetsURL = candidateURLs.first(where: {
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDir) && isDir.boolValue
            }) else {
                return
            }
            
            do {
                let folderContents = try FileManager.default.contentsOfDirectory(
                    at: signingAssetsURL,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: .skipsHiddenFiles
                )
                
                var importedAny = false
                for folderURL in folderContents {
                    let isDir = (try? folderURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    guard isDir else { continue }
                    
                    let certName = folderURL.lastPathComponent
                    
                    let p12Url = folderURL.appendingPathComponent("cert.p12")
                    let provisionUrl = folderURL.appendingPathComponent("cert.mobileprovision")
                    let passwordUrl = folderURL.appendingPathComponent("cert.txt")
                    
                    guard
                        FileManager.default.fileExists(atPath: p12Url.path),
                        FileManager.default.fileExists(atPath: provisionUrl.path),
                        FileManager.default.fileExists(atPath: passwordUrl.path)
                    else {
                        Logger.misc.warning("Skipping \(certName): missing required files")
                        continue
                    }
                    
                    let password = try String(contentsOf: passwordUrl, encoding: .utf8)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    
                    FR.handleCertificateFiles(
                        p12URL: p12Url,
                        provisionURL: provisionUrl,
                        p12Password: password,
                        certificateName: certName
                    ) { _ in
                        
                    }
                    importedAny = true
                }
                // 仅在确实扫到证书目录时打标，避免空 signing-assets 永久跳过后续重签包
                if importedAny {
                    UserDefaults.standard.set(true, forKey: "feather.didImportDefaultCertificates")
                }
            } catch {
                Logger.misc.error("Failed to list signing-assets: \(error)")
            }
        }

#if SERVER
    private func _downloadSSLCertificates() {
        let directory = URL.documentsDirectory.appendingPathComponent("App/Server")
        let names = ["server.crt", "server.pem", "commonName.txt"]
        guard !names.contains(where: {
            FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
        }) else { return }
        let serverURL = "https://backloop.dev/pack.json"
        
        FR.downloadSSLCertificates(from: serverURL) { success in
            if success {
                print("SSL 证书下载成功")
            } else {
                print("SSL 证书下载失败")
            }
        }
    }
#endif
}
