//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import PhotosUI
import NimbleViews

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
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?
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
		
	// MARK: Body
    var body: some View {
		NBNavigationView(app.name ?? .localized("Unknown"), displayMode: .inline) {
			ScrollViewReader { proxy in
				Form {
					_customizationOptions(for: app)
					_cert()
					_customizationProperties(for: app)
				}
				.disabled(_isSigning)
				.scrollDismissesKeyboard(.interactively)
				.onChange(of: _focusedField) { field in
					guard let field else { return }
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
						withAnimation(.easeInOut(duration: 0.2)) {
							proxy.scrollTo(field, anchor: .center)
						}
					}
				}
			}
			.safeAreaInset(edge: .bottom) {
				Button {
					_focusedField = nil
					_start()
				} label: {
					NBSheetButton(title: .localized(_isSigning ? "Signing..." : "Start Signing"))
				}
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
				}

				ToolbarItemGroup(placement: .keyboard) {
					Spacer()
					Button(.localized("Done")) {
						_focusedField = nil
					}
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
	@ViewBuilder
	private func _customizationOptions(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Customization")) {
			Menu {
				Button(.localized("Select Alternative Icon")) { _isAltPickerPresenting = true }
				Button(.localized("Choose from Files")) { _isFilePickerPresenting = true }
				Button(.localized("Choose from Photos")) { _isImagePickerPresenting = true }
			} label: {
				HStack(spacing: 12) {
					if let icon = appIcon {
						Image(uiImage: icon)
							.appIconStyle(size: 55)
					} else {
						FRAppIconView(app: app, size: 55)
					}
					Spacer(minLength: 8)
					Image(systemName: "chevron.right")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.tertiary)
				}
				.contentShape(Rectangle())
			}
			.buttonStyle(.plain)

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
	}
	
	@ViewBuilder
	private func _cert() -> some View {
		NBSection(.localized("Signing")) {
			NavigationLink {
				CertificatesView(selectedCert: $_temporaryCertificate)
			} label: {
				if let cert = _selectedCert() {
					CertificatesCellView(
						cert: cert,
						style: .row
					)
				} else {
					Text(.localized("No Certificates"))
						.foregroundStyle(.secondary)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
			}
		}
	}
	
	@ViewBuilder
	private func _customizationProperties(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Advanced")) {
			Toggle(isOn: $_temporaryOptions.removeProvisioning) {
				_advancedRowLabel(.localized("Remove Provisioning"), systemImage: "doc.badge.gearshape")
			}

			Toggle(isOn: $_temporaryOptions.fileSharing) {
				_advancedRowLabel(.localized("File Sharing"), systemImage: "folder.badge.person.crop")
			}

			NavigationLink {
				SigningTweaksView(options: $_temporaryOptions)
			} label: {
				_advancedRowLabel(.localized("Inject Plugins"), systemImage: "plus.square")
			}

			NavigationLink {
				SigningDylibView(
					app: app,
					options: $_temporaryOptions.optional()
				)
			} label: {
				_advancedRowLabel(.localized("Existing Dylibs"), systemImage: "minus.square")
			}

			// 仅当「签名选项」里已配置默认 Key-Value 时显示入口
			if !(_optionsManager.options.infoPlistChanges ?? [:]).isEmpty {
				SigningInfoPlistChangesView(changes: $_temporaryOptions.infoPlistChangesDict)
					.labelStyle(SigningAdvancedRowLabelStyle())
			}

			// Share the native section so iOS 16 and later do not add a section gap.
			NavigationLink {
				Form { SigningOptionsView(
					options: $_temporaryOptions,
					temporaryOptions: _optionsManager.options,
					app: app
				)}
				.navigationTitle(.localized("More Settings"))
			} label: {
				_advancedRowLabel(.localized("More Settings"), systemImage: "slider.horizontal.3")
			}
			.listRowBackground(Color.accentColor.opacity(0.18))
		}
	}

	private func _advancedRowLabel(_ title: LocalizedStringKey, systemImage: String) -> some View {
		Label(title, systemImage: systemImage)
			.labelStyle(SigningAdvancedRowLabelStyle())
	}
	
	@ViewBuilder
	private func _inlineEditCell(
		title: String,
		text: Binding<String>,
		field: SigningEditField,
		autocapitalization: TextInputAutocapitalization = .sentences
	) -> some View {
		HStack(alignment: .center, spacing: 12) {
			Text(title)
				.foregroundStyle(.primary)
				.fixedSize(horizontal: true, vertical: false)
			TextField(title, text: text, axis: .horizontal)
				.multilineTextAlignment(.trailing)
				.textInputAutocapitalization(autocapitalization)
				.autocorrectionDisabled()
				.textFieldStyle(.plain)
				.focused($_focusedField, equals: field)
				.submitLabel(.done)
				.onSubmit { _focusedField = nil }
		}
		// 避免键盘弹出时整页被顶到最上；仅保证当前输入行可见
		.id(field)
	}
}

private struct SigningAdvancedRowLabelStyle: LabelStyle {
	func makeBody(configuration: Configuration) -> some View {
		Label {
			configuration.title
		} icon: {
			configuration.icon
				.font(.body.weight(.medium))
				.foregroundStyle(Color.accentColor)
				.frame(width: 22)
				.accessibilityHidden(true)
		}
		.labelStyle(.titleAndIcon)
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
