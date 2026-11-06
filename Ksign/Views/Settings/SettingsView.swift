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
    @AppStorage("feather.selectedCert") private var _storedSelectedCert: Int = 0
    @AppStorage("kyq.bound.udid") private var _storedBoundUDID: String = ""
    @State private var _didCopyUDID = false
    @FetchRequest(
        entity: CertificatePair.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
        animation: .snappy
    ) private var _certificates: FetchedResults<CertificatePair>
    
    private var selectedCertificate: CertificatePair? {
        guard
            _storedSelectedCert >= 0,
            _storedSelectedCert < _certificates.count
        else {
            return nil
        }
        return _certificates[_storedSelectedCert]
    }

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
                    NavigationLink(destination: AppIconView()) {
                        Label(.localized("App Icon"), systemImage: "app.badge")
                    }
					NavigationLink(destination: AppearanceView()) {
                        Label(.localized("Appearance"), systemImage: "paintbrush")
                    }
				}
                
                NBSection(.localized("Certificates")) {
                    
                    if let cert = selectedCertificate {
                        CertificatesCellView(cert: cert)
                    } else {
                        Text(.localized("No Certificate"))
                            .font(.footnote)
                            .foregroundColor(.disabled())
                    }
                    NavigationLink(destination: CertificatesView()) {
                        Label(.localized("Certificates"), systemImage: "signature")
                    }
                 
                } footer: {
                    Text(.localized("Add and manage certificates used for signing applications."))
                }
				
				NBSection(.localized("Features")) {
                    NavigationLink(destination: LogsView(manager: LogsManager.shared)) {
                        Label(.localized("Logs"), systemImage: "doc.text")
                    }
					NavigationLink(destination: AppFeaturesView()) {
                        Label(.localized("App Features"), systemImage: "sparkles")
                    }
					NavigationLink(destination: ConfigurationView()) {
                        Label(.localized("Signing Options"), systemImage: "gear")
                    }
					NavigationLink(destination: ArchiveView()) {
                        Label(.localized("Archive & Extraction"), systemImage: "archivebox")
                    }
					NavigationLink(destination: InstallationView()) {
                        Label(.localized("Installation"), systemImage: "server.rack")
                    }
				}
				
				_directories()
                
                Section {
                    NavigationLink(destination: ResetView()) {
                        Label(.localized("Reset"), systemImage: "trash")
                    }
                } footer: {
                    Text(.localized("Reset the applications sources, certificates, apps, and general contents."))
                }

				_appVersionCard()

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
                Text(.localized("No bound UDID yet. It appears after signing with a device UDID."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

	@ViewBuilder
	private func _directories() -> some View {
		NBSection(.localized("Misc")) {
			Button(.localized("Open Documents"), systemImage: "folder") {
				UIApplication.open(URL.documentsDirectory.toSharedDocumentsURL()!)
			}
			Button(.localized("Open Archives"), systemImage: "folder") {
				UIApplication.open(FileManager.default.archives.toSharedDocumentsURL()!)
			}
		} footer: {
			Text(.localized("All of Ksign files except certificates are contained in the documents directory, here are some quick links to these."))
		}
	}

	/// 设置页最底部：左侧图标+工具名，右侧版本号（一排）
	@ViewBuilder
	private func _appVersionCard() -> some View {
		Section {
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
			.accessibilityElement(children: .combine)
			.accessibilityLabel("\(Bundle.main.name) \(Bundle.main.version)")
		}
	}

	private static func _currentAppIcon() -> UIImage {
		if let alt = UIApplication.shared.alternateIconName,
		   let image = UIImage(named: alt) {
			return image
		}
		if let name = Bundle.main.iconFileName,
		   let image = UIImage(named: name) {
			return image
		}
		return UIImage(named: "AppIcon")
			?? UIImage(named: "App_Unknown")
			?? UIImage()
	}
}
