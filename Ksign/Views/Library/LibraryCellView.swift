//
//  LibraryAppIconView.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI
import UIKit
import NimbleExtensions
import NimbleViews

// MARK: - View
struct LibraryCellView: View {
	@AppStorage("Feather.libraryCellAppearance") private var _libraryCellAppearance: Int = 0
	var certInfo: Date.ExpirationInfo? {
		Storage.shared.getCertificate(from: app)?.expiration?.expirationInfo()
	}
	
	var app: AppInfoPresentable
	/// 由父视图显式传入，避免 EditMode 环境与自定义 Edit 按钮脱节
	var isEditing: Bool = false
	@Binding var selectedInfoAppPresenting: AnyApp?
	@Binding var selectedSigningAppPresenting: AnyApp?
	@Binding var selectedInstallAppPresenting: AnyApp?
	@Binding var selectedAppDylibsPresenting: AnyApp?
	@Binding var selectedApps: Set<String>
	@Binding var actionMenuApp: AnyApp?
	@Binding var actionMenuAnchor: CGRect
	@State private var _suppressTapAfterLongPress = false
	@State private var _rowGlobalFrame: CGRect = .zero
	
	private var _isSelected: Bool {
		selectedApps.contains(app.uuid ?? "")
	}

	private var _isActionMenuTarget: Bool {
		guard let uuid = app.uuid, let menuUUID = actionMenuApp?.base.uuid else { return false }
		return uuid == menuUUID && !isEditing
	}

	private let _highlightCorner: CGFloat = 16
	private let _highlightPadH: CGFloat = 10
	private let _highlightPadV: CGFloat = 6

	private var _isLargeScreen: Bool {
		UIScreen.main.bounds.height >= 880
	}

	private var _iconSize: CGFloat {
		_isLargeScreen ? 54 : 46
	}

	private var _rowSpacing: CGFloat {
		_isLargeScreen ? 10 : 8
	}

	private var _rowVerticalPadding: CGFloat {
		_isLargeScreen ? 4 : 1
	}
	// MARK: Body
	var body: some View {
        HStack(spacing: _rowSpacing) {
			if isEditing {
				// 纯图标（勿包 Button）：否则会抢走下滑连选手势
				Image(systemName: _isSelected ? "checkmark.circle.fill" : "circle")
					.foregroundColor(_isSelected ? .accentColor : .secondary)
					.font(.title3)
					.frame(width: 28, alignment: .center)
			}
			
			FRAppIconView(app: app, size: _iconSize)
			
			NBTitleWithSubtitleView(
				title: app.name ?? .localized("Unknown"),
				subtitle: _desc,
				linelimit: 0
			)
			
			Spacer()
			
			if !isEditing {
				if app.isSigned, let certInfo = certInfo {
					HStack(spacing: 3) {
						Image(systemName: "clock")
							.font(.system(size: 10))
	                    Text(certInfo.formatted)
							.font(.system(size: 11))
							.fontWeight(.semibold)
					}
					.foregroundColor(.white)
					.padding(.horizontal, 8)
					.padding(.vertical, 4)
					.background(certInfo.color)
					.clipShape(Capsule())
					.padding(.trailing, 2)
				}
				
				Image(systemName: "chevron.right")
					.foregroundColor(.secondary)
					.font(.caption)
			}
		}
		.padding(.vertical, _rowVerticalPadding)
		.padding(.horizontal, _isActionMenuTarget ? _highlightPadH : 0)
		.padding(.vertical, _isActionMenuTarget ? _highlightPadV : 0)
		.background {
			if _isActionMenuTarget {
				RoundedRectangle(cornerRadius: _highlightCorner, style: .continuous)
					.fill(Color(uiColor: .systemBackground))
					.overlay(
						RoundedRectangle(cornerRadius: _highlightCorner, style: .continuous)
							.strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
					)
					.shadow(color: Color.black.opacity(0.10), radius: 12, y: 3)
			}
		}
		.scaleEffect(_isSelected ? 0.98 : 1.0)
		.contentShape(RoundedRectangle(cornerRadius: _isActionMenuTarget ? _highlightCorner : 0, style: .continuous))
		.background(
			GeometryReader { geo in
				Color.clear
					.onAppear { _publishRowFrame(geo.frame(in: .global)) }
					.onChange(of: geo.frame(in: .global)) { _publishRowFrame($0) }
			}
		)
		.onChange(of: actionMenuApp?.base.uuid) { _ in
			if _isActionMenuTarget {
				actionMenuAnchor = _rowGlobalFrame
			}
		}
		.onTapGesture {
			if _suppressTapAfterLongPress {
				_suppressTapAfterLongPress = false
				return
			}
			if isEditing {
				_toggleSelection()
			} else if app.isSigned {
				_presentActionMenu()
			} else {
				selectedSigningAppPresenting = AnyApp(base: app, signAndInstall: true)
			}
		}
		.modifier(LibraryDownloadedLongPressModifier(
			enabled: !isEditing && !app.isSigned,
			suppressTapAfterLongPress: $_suppressTapAfterLongPress,
			onLongPress: {
				_presentActionMenu()
			}
		))
		.swipeActions {
			if !isEditing {
				_actions(for: app)
			}
		}
	}
	
	private var _desc: String {
		if
			let version = app.version,
			let id = app.identifier
		{
			return "\(version) • \(id)"
		} else {
			return .localized("Unknown")
		}
	}
	
	private func _publishRowFrame(_ frame: CGRect) {
		_rowGlobalFrame = frame
		if _isActionMenuTarget {
			actionMenuAnchor = frame
		}
	}

	private func _presentActionMenu() {
		actionMenuAnchor = _rowGlobalFrame
		actionMenuApp = AnyApp(base: app)
	}

	private func _toggleSelection() {
		guard let uuid = app.uuid else { return }
		
		let impactFeedback = UIImpactFeedbackGenerator(style: .light)
		impactFeedback.impactOccurred()
		
		withAnimation(.spring(response: 0.4, dampingFraction: 0.8, blendDuration: 0)) {
			if _isSelected {
				selectedApps.remove(uuid)
			} else {
				selectedApps.insert(uuid)
			}
		}
	}
}

// MARK: - Downloaded long press（已下载长按弹出原菜单）
private struct LibraryDownloadedLongPressModifier: ViewModifier {
	let enabled: Bool
	@Binding var suppressTapAfterLongPress: Bool
	var onLongPress: () -> Void

	func body(content: Content) -> some View {
		if enabled {
			content.onLongPressGesture(minimumDuration: 0.45) {
				suppressTapAfterLongPress = true
				UIImpactFeedbackGenerator(style: .medium).impactOccurred()
				onLongPress()
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
					suppressTapAfterLongPress = false
				}
			}
		} else {
			content
		}
	}
}

// MARK: - Extension: View
extension LibraryCellView {
	@ViewBuilder
	private func _actions(for app: AppInfoPresentable) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			Storage.shared.deleteApp(for: app)
		}
	}
	
	@ViewBuilder
	private func _buttonActions(for app: AppInfoPresentable) -> some View {
		Group {
			if app.isSigned {
				Button {
					selectedInstallAppPresenting = AnyApp(base: app)
				} label: {
					FRExpirationPillView(
						title: .localized("Install"),
						showOverlay: _libraryCellAppearance == 0,
						expiration: certInfo
					)
				}
			} else {
				Button {
					selectedSigningAppPresenting = AnyApp(base: app)
				} label: {
					FRExpirationPillView(
						title: .localized("Sign"),
						showOverlay: true,
						expiration: nil
					)
				}
			}
		}
		.buttonStyle(.borderless)
	}
}
