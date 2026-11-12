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
    
    // MARK: Body
    var body: some View {
        if (temporaryOptions == nil) {
            NBSection(.localized("Protection")) {
                _toggle(.localized("PPQ Protection"),
                        systemImage: "shield.fill",
                        isOn: $options.ppqProtection,
                        temporaryValue: temporaryOptions?.ppqProtection
                )
                #warning("add dynamic protect (itunes api)")
//                _toggle("Dynamic Protection",
//                        systemImage: "shield.lefthalf.filled",
//                        isOn: $options.dynamicProtection,
//                        temporaryValue: temporaryOptions?.dynamicProtection
//                )
//                    .disabled(!options.ppqProtection)
            } footer: {
                Text(.localized("Enabling any protection will append a random string to the bundleidentifiers of the apps you sign, this is to ensure your Apple ID does not get flagged by Apple. However, when using a signing service you can ignore this."))
            }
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
        }
        
        NBSection(.localized("App Features")) {
            _toggle(.localized("File Sharing"),
                    systemImage: "folder.badge.person.crop",
                    isOn: $options.fileSharing,
                    temporaryValue: temporaryOptions?.fileSharing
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
    
    private var _ipaFilenameRulesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text(.localized("IPA Filename Rules"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                
                FlowLayout(spacing: 8) {
                    ForEach(Options.IPAFilenameTag.allCases, id: \.self) { tag in
                        let selected = options.effectiveIPAFilenameTags.contains(tag)
                        Button {
                            _toggleIPAFilenameTag(tag)
                        } label: {
                            Text(String.localized(tag.localizationKey))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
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
                Text(String(describing: value))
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

// Simple wrapping chip layout for filename tags.
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = _arrange(proposal: proposal, subviews: subviews)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = _arrange(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
    
    private func _arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
            width = max(width, x - spacing)
        }
        
        return (CGSize(width: width, height: y + rowHeight), frames)
    }
}
