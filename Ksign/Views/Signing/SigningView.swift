//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import PhotosUI
import NimbleViews
import Zsign

// MARK: - View
struct SigningView: View {
	@Environment(\.dismiss) var dismiss

	@StateObject private var _optionsManager = OptionsManager.shared
	
	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _temporaryCertificate: Int
	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isSigning = false
	@State private var _isProjectConfigPresenting = false
	@State private var _isEditingApp = false
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?
	@State private var _removableDylibCount = 0
	@FocusState private var _focusedField: SigningEditField?

	private enum SigningEditField: Hashable {
		case name, identifier, version
	}
	
	var signAndInstall: Bool = false
	
	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .default
	) private var certificates: FetchedResults<CertificatePair>
	
	private func _selectedCert() -> CertificatePair? {
		guard !certificates.isEmpty else { return nil }
		if certificates.indices.contains(_temporaryCertificate) {
			return certificates[_temporaryCertificate]
		}
		// 索引失效（删证后等）时回退第一张，避免签名区空白
		return certificates[0]
	}
	
	private func _clampSelectedCertificate() {
		guard !certificates.isEmpty else { return }
		guard !certificates.indices.contains(_temporaryCertificate) else { return }
		_temporaryCertificate = 0
		UserDefaults.standard.set(0, forKey: "feather.selectedCert")
	}
	
	var app: AppInfoPresentable
	
	init(app: AppInfoPresentable, signAndInstall: Bool = false) {
		self.app = app
		self.signAndInstall = signAndInstall
		let storedCert = UserDefaults.standard.integer(forKey: "feather.selectedCert")
		__temporaryCertificate = State(initialValue: storedCert)
	}

	private var _displayName: String {
		_temporaryOptions.appName ?? app.name ?? .localized("Unknown")
	}

	private var _displayIdentifier: String {
		_temporaryOptions.appIdentifier ?? app.identifier ?? ""
	}

	private var _displayVersion: String {
		_temporaryOptions.appVersion ?? app.version ?? ""
	}

	private var _minimumRequirementText: String {
		let value = _temporaryOptions.minimumAppRequirement
		return value == "Default" ? .localized("Default") : value
	}

	private var _showsDefaultKeyValue: Bool {
		!(_optionsManager.options.infoPlistChanges ?? [:]).isEmpty
	}
		
	// MARK: Body
    var body: some View {
		NBNavigationView("签名详情", displayMode: .inline) {
			ScrollView {
				VStack(alignment: .leading, spacing: 8) {
					_appCard
					_sectionLabel("签名证书")
					_certCard
					_sectionLabel(.localized("Plugin Management"))
					_pluginCard
					_sectionLabel("当前配置")
					_configCard
				}
				.padding(.horizontal, 16)
				.padding(.top, 8)
				.padding(.bottom, 12)
			}
			.background(Color(.systemGroupedBackground))
			.disabled(_isSigning)
			.safeAreaInset(edge: .bottom) {
				HStack(spacing: 10) {
					Button {
						_focusedField = nil
						_isProjectConfigPresenting = true
					} label: {
						Label("应用配置", systemImage: "slider.horizontal.3")
							.font(.body.weight(.semibold))
							.frame(maxWidth: .infinity)
							.frame(height: 50)
							.foregroundStyle(Color.accentColor)
							.background(
								Color.accentColor.opacity(0.16),
								in: RoundedRectangle(cornerRadius: 14, style: .continuous)
							)
					}
					.buttonStyle(.plain)

					Button {
						_focusedField = nil
						_start()
					} label: {
						Label(
							.localized(_isSigning ? "Signing..." : "Start Signing"),
							systemImage: "hammer"
						)
						.font(.body.weight(.semibold))
						.frame(maxWidth: .infinity)
						.frame(height: 50)
						.foregroundStyle(.white)
						.background(
							Color.accentColor,
							in: RoundedRectangle(cornerRadius: 14, style: .continuous)
						)
					}
					.buttonStyle(.plain)
				}
				.padding(.horizontal, 16)
				.padding(.vertical, 10)
				.background(.bar)
				.disabled(_isSigning)
			}
			.toolbar {
				NBToolbarButton(role: .dismiss)
				
				NBToolbarButton(
					.localized("Reset"),
					style: .text,
					placement: .topBarTrailing
				) {
					_temporaryOptions = OptionsManager.shared.options
					_ = _temporaryOptions.applyDefaultPluginGroup()
					appIcon = nil
					_focusedField = nil
					_isEditingApp = false
					_isProjectConfigPresenting = false
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) { SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: .constant(true)) }
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.image],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self.appIcon = UIImage.fromFile(selectedFileURL)?.resizeToSquare()
					}
				)
			}
			.sheet(isPresented: $_isProjectConfigPresenting) {
				SigningProjectConfigView(
					options: $_temporaryOptions,
					app: app,
					defaultOptions: _optionsManager.options,
					showsKeyValue: _showsDefaultKeyValue
				)
			}
			.sheet(isPresented: $_isEditingApp) {
				_editSheet
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }
				
				Task {
					if let data = try? await newValue.loadTransferable(type: Data.self),
					   let image = UIImage(data: data)?.resizeToSquare() {
						appIcon = image
					}
				}
			}
			.animation(.default, value: _isSigning)
		}
		.onAppear {
			_clampSelectedCertificate()
			_loadRemovableDylibCount()
			// ppq protection
			if
				_optionsManager.options.ppqProtection,
				let identifier = app.identifier,
				let cert = _selectedCert(),
				cert.ppQCheck
			{
				_temporaryOptions.appIdentifier = "\(identifier).\(_optionsManager.options.ppqString)"
			}
			
			if
				let currentBundleId = app.identifier,
				let newBundleId = _temporaryOptions.identifiers[currentBundleId]
			{
				_temporaryOptions.appIdentifier = newBundleId
			}
			
			if
				let currentName = app.name,
				let newName = _temporaryOptions.displayNames[currentName]
			{
				_temporaryOptions.appName = newName
			}
			
			if _optionsManager.options.prefix != nil || _optionsManager.options.suffix != nil {
				var name = app.name ?? ""
				
				if
					let dictName = _temporaryOptions.displayNames[name]
				{
					name = dictName
				}
				
				if let prefix = _optionsManager.options.prefix {
					name = prefix + name
				}
				
				if let suffix = _optionsManager.options.suffix {
					name = name + suffix
				}
				
				_temporaryOptions.appName = name
			}
			
			// 应用默认插件分组（文件名 → injectionFiles）
			_ = _temporaryOptions.applyDefaultPluginGroup()
		}
		.onChange(of: certificates.count) { _ in
			_clampSelectedCertificate()
		}
		.onChange(of: _temporaryCertificate) { newValue in
			UserDefaults.standard.set(newValue, forKey: "feather.selectedCert")
		}
	}
}

// MARK: - Extension: View
extension SigningView {
	private var _appCard: some View {
		VStack(alignment: .leading, spacing: 12) {
			HStack(spacing: 12) {
				Menu {
					Button(.localized("Select Alternative Icon")) { _isAltPickerPresenting = true }
					Button(.localized("Choose from Files")) { _isFilePickerPresenting = true }
					Button(.localized("Choose from Photos")) { _isImagePickerPresenting = true }
				} label: {
					ZStack(alignment: .bottomTrailing) {
						Group {
							if let icon = appIcon {
								Image(uiImage: icon)
									.appIconStyle(size: 56)
							} else {
								FRAppIconView(app: app, size: 56)
							}
						}
						Image(systemName: "pencil")
							.font(.system(size: 9, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 18, height: 18)
							.background(Color.accentColor, in: Circle())
							.offset(x: 3, y: 3)
					}
				}

				VStack(alignment: .leading, spacing: 3) {
					Text(_displayName)
						.font(.title3.weight(.semibold))
						.lineLimit(1)
					Text(_displayIdentifier)
						.font(.footnote)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}

				Spacer(minLength: 8)

				Button {
					_isEditingApp = true
				} label: {
					Image(systemName: "pencil")
						.font(.body.weight(.semibold))
						.foregroundStyle(Color.accentColor)
						.frame(width: 32, height: 32)
						.overlay(
							Circle()
								.strokeBorder(Color.accentColor, lineWidth: 1.5)
						)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("编辑名称、标识符和版本")
			}

			HStack(spacing: 8) {
				Button {
					_isEditingApp = true
				} label: {
					HStack(spacing: 3) {
						Text("v\(_displayVersion)")
							.font(.caption.weight(.semibold))
						Image(systemName: "pencil")
							.font(.caption2.weight(.semibold))
					}
					.foregroundStyle(Color.accentColor)
				}
				.buttonStyle(.plain)
				.accessibilityLabel("编辑版本")

				_chip(text: "插件 \(_temporaryOptions.injectionFiles.count)", emphasized: false, showsPencil: false)
				_chip(text: _minimumRequirementText, emphasized: false, showsPencil: false)
			}
		}
		.padding(14)
		.background(
			Color(.secondarySystemGroupedBackground),
			in: RoundedRectangle(cornerRadius: 18, style: .continuous)
		)
	}

	private var _certCard: some View {
		NavigationLink {
			CertificatesView(selectedCert: $_temporaryCertificate)
		} label: {
			HStack(spacing: 10) {
				if let cert = _selectedCert() {
					CertificatesCellView(cert: cert, style: .row)
				} else {
					Text(.localized("No Certificates"))
						.foregroundStyle(.secondary)
				}
				Spacer(minLength: 0)
				Image(systemName: "chevron.right")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.padding(14)
			.background(
				Color(.secondarySystemGroupedBackground),
				in: RoundedRectangle(cornerRadius: 18, style: .continuous)
			)
		}
		.buttonStyle(.plain)
	}

	private var _pluginCard: some View {
		VStack(spacing: 0) {
			NavigationLink {
				SigningTweaksView(options: $_temporaryOptions)
			} label: {
				_navRow(
					title: .localized("Inject Plugins"),
					systemImage: "plus.square",
					trailing: _temporaryOptions.injectionFiles.isEmpty
						? "未添加"
						: "\(_temporaryOptions.injectionFiles.count) 个"
				)
			}
			.buttonStyle(.plain)

			Divider().padding(.leading, 48)

			NavigationLink {
				SigningDylibView(
					app: app,
					options: $_temporaryOptions.optional()
				)
			} label: {
				_navRow(
					title: .localized("Existing Dylibs"),
					systemImage: "minus.square",
					trailing: "\(_removableDylibCount) 个"
				)
			}
			.buttonStyle(.plain)
		}
		.background(
			Color(.secondarySystemGroupedBackground),
			in: RoundedRectangle(cornerRadius: 18, style: .continuous)
		)
	}

	private var _configCard: some View {
		VStack(spacing: 0) {
			Button {
				_temporaryOptions.fileSharing.toggle()
			} label: {
				_navRow(
					title: .localized("File Sharing"),
					systemImage: "folder.badge.person.crop",
					trailing: _temporaryOptions.fileSharing ? "已开启" : "已关闭",
					showsChevron: false
				)
			}
			.buttonStyle(.plain)

			Divider().padding(.leading, 48)

			Button {
				_temporaryOptions.removeProvisioning.toggle()
			} label: {
				_navRow(
					title: .localized("Remove Provisioning"),
					systemImage: "doc.badge.gearshape",
					trailing: _temporaryOptions.removeProvisioning ? "已开启" : "已关闭",
					showsChevron: false
				)
			}
			.buttonStyle(.plain)

			if _showsDefaultKeyValue {
				Divider().padding(.leading, 48)

				NavigationLink {
					SigningInfoPlistChangesEditorView(changes: $_temporaryOptions.infoPlistChangesDict)
						.navigationTitle(.localized("Key - Value"))
				} label: {
					_navRow(
						title: .localized("Key - Value"),
						systemImage: "list.bullet.rectangle",
						trailing: "\((_temporaryOptions.infoPlistChanges ?? [:]).count)"
					)
				}
				.buttonStyle(.plain)
			}
		}
		.background(
			Color(.secondarySystemGroupedBackground),
			in: RoundedRectangle(cornerRadius: 18, style: .continuous)
		)
	}

	private var _editSheet: some View {
		NavigationStack {
			Form {
				_inlineEditCell(
					title: .localized("Name"),
					text: Binding(
						get: { _temporaryOptions.appName ?? app.name ?? "" },
						set: { _temporaryOptions.appName = $0 }
					),
					field: .name
				)
				_inlineEditCell(
					title: .localized("Identifier"),
					text: Binding(
						get: { _temporaryOptions.appIdentifier ?? app.identifier ?? "" },
						set: { _temporaryOptions.appIdentifier = $0 }
					),
					field: .identifier,
					autocapitalization: .never
				)
				_inlineEditCell(
					title: .localized("Version"),
					text: Binding(
						get: { _temporaryOptions.appVersion ?? app.version ?? "" },
						set: { _temporaryOptions.appVersion = $0 }
					),
					field: .version,
					autocapitalization: .never
				)
			}
			.navigationTitle(.localized("Customization"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .topBarTrailing) {
					Button(.localized("Done")) {
						_focusedField = nil
						_isEditingApp = false
					}
				}
				ToolbarItemGroup(placement: .keyboard) {
					Spacer()
					Button(.localized("Done")) {
						_focusedField = nil
					}
				}
			}
		}
		.presentationDetents([.medium])
	}

	private func _sectionLabel(_ title: String) -> some View {
		Text(title)
			.font(.footnote)
			.foregroundStyle(.secondary)
			.padding(.horizontal, 4)
			.padding(.top, 8)
	}

	private func _chip(text: String, emphasized: Bool, showsPencil: Bool) -> some View {
		HStack(spacing: 4) {
			Text(text)
				.font(.caption.weight(.semibold))
				.lineLimit(1)
			if showsPencil {
				Image(systemName: "pencil")
					.font(.caption2.weight(.semibold))
			}
		}
		.foregroundStyle(emphasized ? Color.accentColor : Color.secondary)
		.padding(.horizontal, 10)
		.padding(.vertical, 6)
		.background(
			emphasized ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill),
			in: Capsule()
		)
	}

	private func _navRow(
		title: String,
		systemImage: String,
		trailing: String?,
		showsChevron: Bool = true
	) -> some View {
		HStack(spacing: 10) {
			Image(systemName: systemImage)
				.font(.body.weight(.medium))
				.foregroundStyle(Color.accentColor)
				.frame(width: 22)
			Text(title)
				.foregroundStyle(.primary)
			Spacer(minLength: 8)
			if let trailing {
				Text(trailing)
					.foregroundStyle(.secondary)
			}
			if showsChevron {
				Image(systemName: "chevron.right")
					.font(.caption.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
		}
		.padding(.horizontal, 14)
		.padding(.vertical, 14)
		.contentShape(Rectangle())
	}

	private func _inlineEditCell(
		title: String,
		text: Binding<String>,
		field: SigningEditField,
		autocapitalization: TextInputAutocapitalization = .sentences
	) -> some View {
		HStack(alignment: .center, spacing: 12) {
			Text(title)
				.fixedSize(horizontal: true, vertical: false)
			TextField(title, text: text)
				.multilineTextAlignment(.trailing)
				.textInputAutocapitalization(autocapitalization)
				.autocorrectionDisabled()
				.textFieldStyle(.plain)
				.focused($_focusedField, equals: field)
				.submitLabel(.done)
				.onSubmit { _focusedField = nil }
		}
	}

	private func _loadRemovableDylibCount() {
		guard let path = Storage.shared.getAppDirectory(for: app) else {
			_removableDylibCount = 0
			return
		}
		let bundle = Bundle(url: path)
		let execPath = path.appendingPathComponent(bundle?.exec ?? "").relativePath
		let allDylibs = Zsign.listDylibs(appExecutable: execPath).map { $0 as String }
		_removableDylibCount = allDylibs.filter {
			$0.hasPrefix("@rpath") || $0.hasPrefix("@executable_path")
		}.count
	}
}

// MARK: - Extension: View (import)
extension SigningView {
	private func _start() {
		guard _selectedCert() != nil || _temporaryOptions.doAdhocSigning || _temporaryOptions.onlyModify else {
			UIAlertController.showAlertWithOk(
				title: .localized("No Certificate"),
				message: .localized("Please go to settings and import a valid certificate"),
				isCancel: true
			)
			return
		}

		let generator = UIImpactFeedbackGenerator(style: .light)
		generator.impactOccurred()
		_isSigning = true
		FR.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert()
		) { [self] error in
			if let error {
				let ok = UIAlertAction(title: .localized("Dismiss"), style: .cancel) { _ in
					dismiss()
				}
				
				UIAlertController.showAlert(
					title: .localized("Signing"),
					message: error.localizedDescription,
					actions: [ok]
				)
			} else {
				// Remove app after signed option thing
				if _temporaryOptions.removeApp && !app.isSigned {
					Storage.shared.deleteApp(for: app)
				}
                
				if signAndInstall {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        NotificationCenter.default.post(
                            name: NSNotification.Name("feather.installApp"),
                            object: nil
                        )
                    }
                }
				dismiss()
			}
		}
	}
}
