//
//  SettingsView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import NimbleViews
import UIKit

// MARK: - View
struct SettingsView: View {
    @AppStorage("kyq.bound.udid") private var _storedBoundUDID: String = ""
    @State private var _didCopyUDID = false
	@ObservedObject private var _udidCapture = UDIDCaptureService.shared

    /// 签包装入的绑定 UDID：Info.plist / 包内文件 / UserDefaults
    private var boundUDID: String? {
        let candidates: [String?] = [
            Bundle.main.object(forInfoDictionaryKey: "com.yyy.sign.udid") as? String,
            Bundle.main.object(forInfoDictionaryKey: "com.kyq.sign.udid") as? String,
            Self._readBundledUDIDFile(),
            _storedBoundUDID.isEmpty ? nil : _storedBoundUDID,
        ]
        for raw in candidates {
            let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func _readBundledUDIDFile() -> String? {
        let fm = FileManager.default
        let roots: [URL] = [
            Bundle.main.bundleURL.appendingPathComponent("kyq-udid.txt"),
            Bundle.main.url(forResource: "kyq-udid", withExtension: "txt"),
        ].compactMap { $0 }

        for url in roots where fm.fileExists(atPath: url.path) {
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }

        let assets = Bundle.main.url(forResource: "signing-assets", withExtension: nil)
            ?? Bundle.main.bundleURL.appendingPathComponent("signing-assets")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: assets.path, isDirectory: &isDir), isDir.boolValue,
              let folders = try? fm.contentsOfDirectory(at: assets, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        else {
            return nil
        }
        for folder in folders {
            let udidFile = folder.appendingPathComponent("udid.txt")
            if let text = try? String(contentsOf: udidFile, encoding: .utf8) {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { return value }
            }
        }
        return nil
    }

	// MARK: Body
    var body: some View {
		NBNavigationView(.localized("Settings"), displayMode: .inline) {
			Form {
                _deviceUDIDSection()

				Section {
					// 应用图标功能保留（AppIconView / 备用图标），仅隐藏设置入口
					NavigationLink(destination: AppearanceView()) {
                        Label("外观修改", systemImage: "paintbrush")
                    }
				}
                
                NBSection(.localized("Certificates")) {
                    // 设置页仅保留入口按钮；证书详情在证书管理页展示
                    NavigationLink(destination: CertificatesView()) {
                        Label("证书管理", systemImage: "signature")
                    }
                } footer: {
                    Text(.localized("Add and manage certificates used for signing applications."))
                }
				
				NBSection(.localized("Features")) {
                    NavigationLink(destination: LogsView(manager: LogsManager.shared)) {
                        Label("日志查看", systemImage: "doc.text")
                    }
					NavigationLink(destination: AppFeaturesView()) {
                        Label(.localized("App Features"), systemImage: "sparkles")
                    }
					NavigationLink(destination: ConfigurationView()) {
                        Label(.localized("Signing Options"), systemImage: "gear")
                    }
					NavigationLink(destination: ArchiveView()) {
                        Label("归档解压", systemImage: "archivebox")
                    }
					NavigationLink(destination: InstallationView()) {
                        Label("安装设置", systemImage: "server.rack")
                    }
				}
				
				_directories()
                
                Section {
                    NavigationLink(destination: ResetView()) {
                        Label("重置管理", systemImage: "trash")
                    }
                } footer: {
                    Text(.localized("Reset the applications sources, certificates, apps, and general contents."))
               }

				_appVersionCard()

            }
			.nbCompactGroupedList()
        }
		.sheet(isPresented: Binding(
			get: { _udidCapture.presentedProfileURL != nil },
			set: { if !$0 { _udidCapture.dismissBrowser() } }
		)) {
			if let url = _udidCapture.presentedProfileURL {
				UDIDSafariView(url: url) {
					_udidCapture.dismissBrowser()
				}
				.ignoresSafeArea()
			}
		}
    }
}

// MARK: - View extension
extension SettingsView {
    @ViewBuilder
    private func _deviceUDIDSection() -> some View {
        NBSection(.localized("Device")) {
            if let udid = boundUDID {
                HStack(spacing: 10) {
                    Text(.localized("UDID"))
                        .foregroundStyle(.primary)
                    Text(udid)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        UIPasteboard.general.string = udid
                        _didCopyUDID = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            _didCopyUDID = false
                        }
                    } label: {
                        Label(
                            _didCopyUDID ? .localized("Copied") : .localized("Copy"),
                            systemImage: _didCopyUDID ? "checkmark" : "doc.on.doc"
                        )
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .tint(.accentColor)
                }
            } else {
                Text("暂无绑定 UDID，可点「获取 UDID」安装临时描述文件。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

				Button {
					_udidCapture.startCapture()
				} label: {
					if case .preparing = _udidCapture.phase {
						ProgressView()
					} else if case .waitingInstall = _udidCapture.phase {
						Label("等待安装描述文件…", systemImage: "hourglass")
					} else {
						Label("获取 UDID", systemImage: "qrcode.viewfinder")
					}
				}
				.disabled(_udidCapture.isBusy)

				if case .waitingInstall = _udidCapture.phase {
					Text("请到系统「设置 → 通用 → VPN与设备管理」安装已下载的描述文件。安装成功后会自动返回可玩签并写入 UDID。")
						.font(.caption)
						.foregroundStyle(.secondary)
					Button("取消", role: .cancel) {
						_udidCapture.cancel()
					}
				} else if case .failed(let message) = _udidCapture.phase {
					Text(message)
						.font(.caption)
						.foregroundStyle(.red)
				}
            }
        }
    }

	@ViewBuilder
	private func _directories() -> some View {
		NBSection(.localized("Misc")) {
			Button(.localized("Open Documents"), systemImage: "folder") {
				if let url = URL.documentsDirectory.toSharedDocumentsURL() {
					UIApplication.open(url)
				}
			}
			Button(.localized("Open Archives"), systemImage: "folder") {
				if let url = FileManager.default.archives.toSharedDocumentsURL() {
					UIApplication.open(url)
				}
			}
		} footer: {
			Text(.localized("All of Ksign files except certificates are contained in the documents directory, here are some quick links to these."))
		}
	}

	/// 设置页最底部：左侧图标+工具名，右侧版本号（一排）；点击打开官网
	@ViewBuilder
	private func _appVersionCard() -> some View {
		Section {
			Button {
				if let url = URL(string: "https://i.kyzsalist.cn") {
					UIApplication.open(url)
				}
			} label: {
				HStack(spacing: 12) {
					Image(uiImage: Self._currentAppIcon())
						.appIconStyle(size: 36)

					Text(Bundle.main.name)
						.font(.body.weight(.semibold))
						.foregroundStyle(.primary)
						.lineLimit(1)

					Spacer(minLength: 8)

					Text(Bundle.main.version)
						.font(.subheadline.monospacedDigit())
						.foregroundStyle(.secondary)
				}
				.padding(.vertical, 4)
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)
			.accessibilityElement(children: .combine)
			.accessibilityLabel("\(Bundle.main.name) \(Bundle.main.version)")
			.accessibilityHint("打开 https://i.kyzsalist.cn")
		}
	}

	private static func _currentAppIcon() -> UIImage {
		AppIconImage.current()
	}
}
