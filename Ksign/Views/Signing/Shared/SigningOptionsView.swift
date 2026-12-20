//
//  SigningOptionsSharedView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct SigningOptionsView: View {
    @Binding var options: Options
    var temporaryOptions: Options?
    /// 签名页传入：用于在「设置」内展示「插件管理」相关入口（分组 / 动态库 / 框架 / 插件）
    var app: AppInfoPresentable? = nil
    
    // MARK: Body
    var body: some View {
        if (temporaryOptions == nil) {
            _ipaFilenameRulesSection
            Section {
                _toggle(.localized("Remove app after signed"),
                        systemImage: "trash",
                        isOn: $options.removeApp,
                        temporaryValue: temporaryOptions?.removeApp
                )
            } footer: {
                Text(.localized("This will remove app after signed (Downloaded apps)"))
            }
            Section {
                NavigationLink {
                    PluginGroupsView()
                } label: {
                    HStack {
                        Label(.localized("Plugin Groups"), systemImage: "puzzlepiece.extension")
                        Spacer()
                        Text("\(options.effectivePluginGroups.count)")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(.localized("Preset plugin packs for signing. Pick a group when signing an app."))
            }
        } else {
            NBSection(.localized("General")) {
                _picker(.localized("Appearance"),
                        systemImage: "paintpalette",
                        selection: $options.appAppearance,
                        values: Options.appAppearanceValues,
                        id: \.description
                )
                
                _picker(.localized("Minimum Requirement"),
                        systemImage: "ruler",
                        selection: $options.minimumAppRequirement,
                        values: Options.appMinimumAppRequirementValues,
                        id: \.description
                )
            }
            Section {
                _toggle(.localized("Remove app after signed"),
                        systemImage: "trash",
                        isOn: $options.removeApp,
                        temporaryValue: temporaryOptions?.removeApp
                )
                _toggle(.localized("Only modify (No signing)"),
                        systemImage: "pencil.slash",
                        isOn: $options.onlyModify,
                        temporaryValue: temporaryOptions?.onlyModify
                )
            }
            
            // 「插件管理」：与下方「应用功能」同级分区标题；列表默认展开
            NBSection(.localized("Plugin Management")) {
                _pluginGroupPicker
                
                if let app {
                    NavigationLink {
                        SigningDylibView(
                            app: app,
                            options: $options.optional()
                        )
                    } label: {
                        Label(.localized("Existing Dylibs"), systemImage: "doc.badge.gearshape")
                    }
                    
                    NavigationLink {
                        SigningFrameworksView(
                            app: app,
                            options: $options.optional()
                        )
                    } label: {
                        Label(String.localized("Frameworks & PlugIns"), systemImage: "shippingbox")
                    }
                    #if NIGHTLY || DEBUG
                    NavigationLink {
                        SigningEntitlementsView(
                            bindingValue: $options.appEntitlementsFile
                        )
                    } label: {
                        Label(String.localized("Entitlements"), systemImage: "key")
                    }
                    #endif
                    NavigationLink {
                        SigningTweaksView(
                            options: $options
                        )
                    } label: {
                        Label(.localized("Inject Plugins"), systemImage: "plus.app")
                    }
                }
            }
        }
        
        NBSection(.localized("App Features")) {
            _toggle(.localized("File Sharing"),
                    systemImage: "folder.badge.person.crop",
                    isOn: $options.fileSharing,
                    temporaryValue: temporaryOptions?.fileSharing
            )

            _toggle(.localized("Fix White Icon"),
                    systemImage: "app",
                    isOn: $options.isFixWhiteIconOn,
                    temporaryValue: temporaryOptions?.isFixWhiteIconOn
            )

            _toggle(.localized("Fix Dark Icon"),
                    systemImage: "moon",
                    isOn: $options.isFixDarkIconOn,
                    temporaryValue: temporaryOptions?.isFixDarkIconOn
            )
            
            _toggle(.localized("iTunes File Sharing"),
                    systemImage: "music.note.list",
                    isOn: $options.itunesFileSharing,
                    temporaryValue: temporaryOptions?.itunesFileSharing
            )
            
            _toggle(.localized("ProMotion"),
                    systemImage: "speedometer",
                    isOn: $options.proMotion,
                    temporaryValue: temporaryOptions?.proMotion
            )
            
            _toggle(.localized("GameMode"),
                    systemImage: "gamecontroller",
                    isOn: $options.gameMode,
                    temporaryValue: temporaryOptions?.gameMode
            )
            
            _toggle(.localized("iPad Fullscreen"),
                    systemImage: "ipad.landscape",
                    isOn: $options.ipadFullscreen,
                    temporaryValue: temporaryOptions?.ipadFullscreen
            )

            SigningInfoPlistChangesView(changes: $options.infoPlistChangesDict)
        } footer: {
            Text(.localized("These options will change apps behaviours"))
        }
        
        NBSection(.localized("Removal")) {
            _toggle(.localized("Remove Supported Devices"),
                    systemImage: "iphone.slash",
                    isOn: $options.removeSupportedDevices,
                    temporaryValue: temporaryOptions?.removeSupportedDevices
            )
            
            _toggle(.localized("Remove URL Scheme"),
                    systemImage: "ellipsis.curlybraces",
                    isOn: $options.removeURLScheme,
                    temporaryValue: temporaryOptions?.removeURLScheme
            )
            
            _toggle(.localized("Remove Provisioning"),
                    systemImage: "doc.badge.gearshape",
                    isOn: $options.removeProvisioning,
                    temporaryValue: temporaryOptions?.removeProvisioning
            )
            
            _toggle(.localized("Remove Watch Placeholder"),
                    systemImage: "applewatch.slash",
                    isOn: $options.removeWatchPlaceholder,
                    temporaryValue: temporaryOptions?.removeWatchPlaceholder
            )
        } footer: {
            Text(.localized("These options will remove stuff in unsigned IPAs"))
        }
        
        Section {
            _toggle(.localized("Force Localize"),
                    systemImage: "character.bubble",
                    isOn: $options.changeLanguageFilesForCustomDisplayName,
                    temporaryValue: temporaryOptions?.changeLanguageFilesForCustomDisplayName
            )
        } footer: {
            Text(.localized("This will force the app to use localizations"))
        }
        
        NBSection(.localized("Advanced")) {
            _toggle(.localized("Adhoc Signing"),
                    systemImage: "signature",
                    isOn: $options.doAdhocSigning,
                    temporaryValue: temporaryOptions?.doAdhocSigning
            )
        } footer: {
            Text(.localized("Only use this when you have Ad Hoc certificates"))
        }
        
        // Settings only: Display Names / Identifiers / Prefix·Suffix / PPQ — below Advanced, above Experiments
        if temporaryOptions == nil {
            NavigationLink(.localized("Display Names"), destination: ConfigurationDictView(
                title: .localized("Display Names"),
                dataDict: $options.displayNames
            ))
            NavigationLink(.localized("Identifers"), destination: ConfigurationDictView(
                title: .localized("Identifers"),
                dataDict: $options.identifiers
            ))
            Section {
                TextField(.localized("Prefix"), text: Binding(
                    get: { options.prefix ?? "" },
                    set: { options.prefix = $0.isEmpty ? nil : $0 }
                ))
                TextField(.localized("Suffix"), text: Binding(
                    get: { options.suffix ?? "" },
                    set: { options.suffix = $0.isEmpty ? nil : $0 }
                ))
            } footer: {
                Text(.localized("Prefix/Suffix will be added to the app name before and after the app name."))
            }
            NBSection(.localized("Protection")) {
                _toggle(.localized("PPQ Protection"),
                        systemImage: "shield.fill",
                        isOn: $options.ppqProtection,
                        temporaryValue: temporaryOptions?.ppqProtection
                )
                #warning("add dynamic protect (itunes api)")
            } footer: {
                Text(.localized("Enabling any protection will append a random string to the bundleidentifiers of the apps you sign, this is to ensure your Apple ID does not get flagged by Apple. However, when using a signing service you can ignore this."))
            }
        }
        
        NBSection(.localized("Experiments")) {
            _toggle(
                .localized("Replace Substrate with ElleKit"),
                systemImage: "pencil",
                isOn: $options.experiment_replaceSubstrateWithEllekit,
                temporaryValue: temporaryOptions?.experiment_replaceSubstrateWithEllekit
            )
            
            _toggle(
                .localized("Enable Liquid Glass"),
                systemImage: "26.circle",
                isOn: $options.experiment_supportLiquidGlass,
                temporaryValue: temporaryOptions?.experiment_supportLiquidGlass
            )
        } footer: {
            Text(.localized("This option force converts apps to try to use the new liquid glass redesign iOS 26 introduced, this may not work for all applications due to differing frameworks."))
        }
    }
    
    private var _pluginGroupPicker: some View {
        let groups = OptionsManager.shared.options.effectivePluginGroups
        return Picker(selection: Binding(
            get: { options.selectedPluginGroupId ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    let missing = options.applyPluginGroup(nil)
                    _ = missing
                } else if let group = OptionsManager.shared.options.pluginGroup(id: newValue) {
                    let missing = options.applyPluginGroup(group)
                    if !missing.isEmpty {
                        UIAlertController.showAlertWithOk(
                            title: .localized("Plugin Groups"),
                            message: .localized(
                                "Missing %lld plugin(s) in this group; they were skipped.",
                                arguments: Int64(missing.count)
                            )
                        )
                    }
                }
            }
        )) {
            Text(.localized("None")).tag("")
            ForEach(groups) { group in
                Text(group.name).tag(group.id)
            }
        } label: {
            Label(.localized("Plugin Group"), systemImage: "puzzlepiece.extension")
        }
    }
    
    private var _ipaFilenameRulesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(.localized("IPA Filename Rules"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                
                HStack(spacing: 6) {
                    ForEach(Options.IPAFilenameTag.allCases, id: \.self) { tag in
                        let selected = options.effectiveIPAFilenameTags.contains(tag)
                        Button {
                            _toggleIPAFilenameTag(tag)
                        } label: {
                            Text(String.localized(tag.localizationKey))
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            selected ? Color.accentColor : Color.secondary.opacity(0.35),
                                            lineWidth: 1
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                
                Text(
                    String.localized(
                        "Example: %@",
                        arguments: Options.IPAFilenameTag.previewExample(
                            tags: options.effectiveIPAFilenameTags
                        )
                    )
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }
    
    private func _toggleIPAFilenameTag(_ tag: Options.IPAFilenameTag) {
        var tags = options.effectiveIPAFilenameTags
        if let index = tags.firstIndex(of: tag) {
            // Keep at least one tag so export always has a usable name.
            guard tags.count > 1 else { return }
            tags.remove(at: index)
        } else {
            // Preserve CaseIterable display order.
            tags.append(tag)
            tags = Options.IPAFilenameTag.allCases.filter { tags.contains($0) }
        }
        options.effectiveIPAFilenameTags = tags
    }
    
    @ViewBuilder
    private func _picker<SelectionValue, T>(
        _ title: String,
        systemImage: String,
        selection: Binding<SelectionValue>,
        values: [T],
        id: KeyPath<T, SelectionValue>
    ) -> some View where SelectionValue: Hashable {
        Picker(selection: selection) {
            ForEach(values, id: id) { value in
                Text(.localized(String(describing: value)))
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
    
    @ViewBuilder
    private func _toggle(
        _ title: String,
        systemImage: String,
        isOn: Binding<Bool>,
        temporaryValue: Bool? = nil
    ) -> some View {
        Toggle(isOn: isOn) {
            Label {
                if let tempValue = temporaryValue, tempValue != isOn.wrappedValue {
                    Text(title)
                } else {
                    Text(title)
                }
            } icon: {
                Image(systemName: systemImage)
            }
        }
    }
}
