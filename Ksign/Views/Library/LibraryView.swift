//
//  ContentView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import UIKit
import CoreData
import NimbleViews

// MARK: - View
struct LibraryView: View {
	// 勿订阅 DownloadManager：下载进度会高频 objectWillChange，卡住「已下载/已签名」分段切换。
	
	@State private var _selectedInfoAppPresenting: AnyApp?
	@State private var _selectedSigningAppPresenting: AnyApp?
	@State private var _selectedInstallAppPresenting: AnyApp?
	@State private var _selectedAppDylibsPresenting: AnyApp?
	@State private var _actionMenuApp: AnyApp?
	@State private var _actionMenuAnchor: CGRect = .zero
	@State private var _isBulkSigningPresenting = false
    @State private var _isBulkInstallingPresenting = false
	@State private var _isImportingPresenting = false
	@State private var _isDownloadingPresenting = false

	@State private var _alertDownloadString: String = "" // for _isDownloadingPresenting
	@State private var _searchText = ""
	@State private var _selectedTab: Int = 0 // 0 for Downloaded, 1 for Signed
	/// iOS 16：并发导入后强制重建列表，否则行会复用成错误图标/名称
	@State private var _listEpoch = UUID()
	
	// MARK: Edit Mode（Bool，不用系统 EditMode：与自定义 Edit 按钮更稳）
	@State private var _isEditing = false
	@State private var _selectedApps: Set<String> = []
	@State private var _rowFrames: [String: CGRect] = [:]
	@State private var _dragSelectMode: Bool? = nil
	
	@Namespace private var _namespace
	
	// horror
	private func filteredAndSortedApps<T>(from apps: FetchedResults<T>) -> [T] where T: NSManagedObject {
		apps.filter {
			_searchText.isEmpty ||
			(($0.value(forKey: "name") as? String)?.localizedCaseInsensitiveContains(_searchText) ?? false)
		}
	}
	
	private var _filteredSignedApps: [Signed] {
		filteredAndSortedApps(from: _signedApps)
	}
	
	private var _filteredImportedApps: [Imported] {
		filteredAndSortedApps(from: _importedApps)
	}
	
	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: nil
	) private var _signedApps: FetchedResults<Signed>
	
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: nil
	) private var _importedApps: FetchedResults<Imported>
	
	// MARK: Body
    var body: some View {
		NBNavigationView("", displayMode: .inline) {
			// 用真正的 List（勿 NBListAdaptable 外壳）：下滑多选手势要挂在 UIScrollView 上
			List {
				if _selectedTab == 0 {
					ForEach(Array(_filteredImportedApps.enumerated()), id: \.element.objectID) { index, app in
						LibraryCellView(
							app: app,
							isEditing: _isEditing,
							selectedInfoAppPresenting: $_selectedInfoAppPresenting,
							selectedSigningAppPresenting: $_selectedSigningAppPresenting,
							selectedInstallAppPresenting: $_selectedInstallAppPresenting,
							selectedAppDylibsPresenting: $_selectedAppDylibsPresenting,
							selectedApps: $_selectedApps,
							actionMenuApp: $_actionMenuApp,
							actionMenuAnchor: $_actionMenuAnchor
						)
						.id("imp-\(app.uuid ?? "")-\(app.objectID.uriRepresentation().absoluteString)-\(app.name ?? "")-\(app.icon ?? "")")
						.listDragSelectFrame(
							id: app.uuid ?? app.objectID.uriRepresentation().absoluteString,
							frames: $_rowFrames
						)
						.listRowSeparator(_hidesLibrarySeparator(index: index, app: app, previous: index > 0 ? _filteredImportedApps[index - 1] : nil), edges: .top)
						.compatMatchedTransitionSource(id: app.uuid ?? app.objectID.uriRepresentation().absoluteString, ns: _namespace)
					}
				} else {
					ForEach(Array(_filteredSignedApps.enumerated()), id: \.element.objectID) { index, app in
						LibraryCellView(
							app: app,
							isEditing: _isEditing,
							selectedInfoAppPresenting: $_selectedInfoAppPresenting,
							selectedSigningAppPresenting: $_selectedSigningAppPresenting,
							selectedInstallAppPresenting: $_selectedInstallAppPresenting,
							selectedAppDylibsPresenting: $_selectedAppDylibsPresenting,
							selectedApps: $_selectedApps,
							actionMenuApp: $_actionMenuApp,
							actionMenuAnchor: $_actionMenuAnchor
						)
						.id("sig-\(app.uuid ?? "")-\(app.objectID.uriRepresentation().absoluteString)-\(app.name ?? "")-\(app.icon ?? "")")
						.listDragSelectFrame(
							id: app.uuid ?? app.objectID.uriRepresentation().absoluteString,
							frames: $_rowFrames
						)
						.listRowSeparator(_hidesLibrarySeparator(index: index, app: app, previous: index > 0 ? _filteredSignedApps[index - 1] : nil), edges: .top)
						.compatMatchedTransitionSource(id: app.uuid ?? app.objectID.uriRepresentation().absoluteString, ns: _namespace)
					}
				}
			}
			.id("\(_listEpoch.uuidString)-\(_isEditing)")
			.listStyle(.plain)
			.scrollDisabled(_actionMenuApp != nil)
			.listSectionSeparator(.hidden, edges: .top)
			.environment(\.defaultMinListRowHeight, UIScreen.main.bounds.height >= 880 ? 64 : 52)
			.listDragSelect(
				isEnabled: _isEditing,
				frames: $_rowFrames,
				selectedIds: $_selectedApps,
				dragMode: $_dragSelectMode
			)
			.searchable(text: $_searchText, placement: .platform())
			// 入库通知 + 签名后数量变化各刷一次（去掉与入库重复的 finish/count）
			.onReceive(NotificationCenter.default.publisher(for: .featherDidImportApp)) { _ in
				_listEpoch = UUID()
			}
			.onChange(of: _signedApps.count) { _ in
				_listEpoch = UUID()
			}
            .overlay {
                if
                    _filteredSignedApps.isEmpty,
                    _filteredImportedApps.isEmpty
                {
                    if #available(iOS 17, *) {
                        ContentUnavailableView {
                            Label(.localized("No Apps"), systemImage: "questionmark.app.fill")
                        } description: {
                            Text(.localized("Get started by importing your first IPA file."))
                        } actions: {
                            Menu {
                                _importActions()
                            } label: {
                                Text(.localized("Import")).bg()
                            }
                        }
                    } else {
						VStack(spacing: 12) {
							Image(systemName: "questionmark.app.fill")
								.font(.system(size: 40))
								.foregroundStyle(.secondary)
							Text(.localized("No Apps"))
								.font(.headline)
							Text(.localized("Get started by importing your first IPA file."))
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.center)
							Menu {
								_importActions()
							} label: {
								Text(.localized("Import")).bg()
							}
						}
						.padding()
					}
                }
            }
			.toolbar {
				ToolbarItem(placement: .principal) {
					Picker("", selection: $_selectedTab) {
						Text(.localized("Downloaded Apps")).tag(0)
						Text(.localized("Signed Apps")).tag(1)
					}
					.pickerStyle(.segmented)
					.frame(maxWidth: 220)
				}
                ToolbarItem(placement: .topBarLeading) {
					Button {
						withAnimation(.default) {
							if _isEditing {
								_isEditing = false
								_dragSelectMode = nil
								_rowFrames.removeAll()
								_selectedApps.removeAll()
							} else {
								_rowFrames.removeAll()
								_isEditing = true
							}
						}
					} label: {
						if _isEditing {
							Image(systemName: "checkmark.circle.fill")
								.font(.title3)
						} else {
							Text(.localized("Edit"))
						}
					}
                }
                if _isEditing {
					ToolbarItemGroup(placement: .topBarTrailing) {
                        if _selectedTab == 0 {
                            Button {
                                _isBulkSigningPresenting = true
                            } label: {
                                NBButton(.localized("Sign"), systemImage: "signature", style: .icon)
                            }
                            .disabled(_selectedApps.isEmpty)
                        } else {
                            Button {
                                _isBulkInstallingPresenting = true
                            } label: {
                                NBButton(.localized("Install"), systemImage: "square.and.arrow.down")
                            }
                            .disabled(_selectedApps.isEmpty)
                        }
						Button {
							_bulkDeleteSelectedApps()
						} label: {
							NBButton(.localized("Delete"), systemImage: "trash", style: .icon)
						}
						.disabled(_selectedApps.isEmpty)
					}
				} else {
					NBToolbarMenu(
						systemImage: "plus",
						style: .icon,
						placement: .topBarTrailing
					) {
                        _importActions()
                    }
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: TabRouter.selectTabNotification)) { note in
				if let segment = note.userInfo?["librarySegment"] as? Int {
					_selectedTab = segment
				}
			}
			.sheet(item: $_selectedInfoAppPresenting) { app in
				LibraryInfoView(app: app.base)
			}
			.sheet(item: $_selectedInstallAppPresenting) { app in
				InstallPreviewView(app: app.base, isSharing: app.archive)
					.presentationDetents([.height(280)])
					.presentationDragIndicator(.visible)
			}
			.fullScreenCover(item: $_selectedSigningAppPresenting) { app in
				SigningView(app: app.base, signAndInstall: app.signAndInstall)
					.compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
			}
			.fullScreenCover(item: $_selectedAppDylibsPresenting) { app in
                DylibsView(app: app.base)
					.compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
			}
			.fullScreenCover(isPresented: $_isBulkSigningPresenting) {
				BulkSigningView(apps: _selectedApps.compactMap { id in
					(_importedApps.first(where: { $0.uuid == id }) as AppInfoPresentable?)
					?? (_signedApps.first(where: { $0.uuid == id }) as AppInfoPresentable?)
				})
				.compatNavigationTransition(id: _selectedApps.joined(separator: ","), ns: _namespace)
				.onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("ksign.bulkSigningFinished"))) { notification in
					_selectedTab = 1
				}
			}
            .sheet(isPresented: $_isBulkInstallingPresenting) {
				let apps = _selectedApps.compactMap { id in
					(_importedApps.first(where: { $0.uuid == id }) as AppInfoPresentable?)
					?? (_signedApps.first(where: { $0.uuid == id }) as AppInfoPresentable?)
				}
                BulkInstallPreviewView(apps: apps)
					.presentationDetents([
						.height(BulkInstallPreviewView.preferredHeight(for: apps.count))
					])
                .presentationDragIndicator(.visible)
            }
			.sheet(isPresented: $_isImportingPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.ipa, .tipa],
					allowsMultipleSelection: true,
					onDocumentsPicked: { urls in
						guard !urls.isEmpty else { return }
						
						for ipas in urls {
							let id = "FeatherManualDownload_\(UUID().uuidString)"
							let dl = DownloadManager.shared.startArchive(from: ipas, id: id)
							DownloadManager.shared.handlePachageFile(url: ipas, dl: dl) { err in
								if err != nil {
									UIAlertController.showAlertWithOk(title: .localized("Error"), message: .localized("Whoops!, something went wrong when extracting the file. \nMaybe try switching the extraction library in the settings?"))
								}
							}
						}
					}
				)
			}
			.alert(.localized("Import from URL"), isPresented: $_isDownloadingPresenting) {
				TextField(.localized("URL"), text: $_alertDownloadString)
				Button(.localized("Cancel"), role: .cancel) {
					_alertDownloadString = ""
				}
				Button(.localized("OK")) {
					if let url = URL(string: _alertDownloadString) {
						_ = DownloadManager.shared.startDownload(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
					}
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("feather.installApp"))) { notification in
                if let app = _signedApps.first {
                    _selectedInstallAppPresenting = AnyApp(base: app)
				}
			}
        }
		.onChange(of: _isEditing) { editing in
            if !editing {
				_dragSelectMode = nil
				_rowFrames.removeAll()
                DispatchQueue.main.asyncAfter(deadline: .now()) {
                    withAnimation {
                        _selectedApps.removeAll()
                    }
                }
            } else {
				_actionMenuApp = nil
				_actionMenuAnchor = .zero
			}
        }
		.onChange(of: _selectedTab) { _ in
			_dragSelectMode = nil
			_rowFrames.removeAll()
			_selectedApps.removeAll()
			_actionMenuApp = nil
			_actionMenuAnchor = .zero
		}
		.overlay {
				if let menuApp = _actionMenuApp {
					LibraryActionMenuView(
						app: menuApp.base,
						anchor: _actionMenuAnchor,
						onSignAndInstall: {
							_dismissActionMenuThen {
								_selectedSigningAppPresenting = AnyApp(base: menuApp.base, signAndInstall: true)
							}
						},
						onSign: {
							_dismissActionMenuThen {
								_selectedSigningAppPresenting = AnyApp(base: menuApp.base)
							}
						},
						onInstall: {
							_dismissActionMenuThen {
								_selectedInstallAppPresenting = AnyApp(base: menuApp.base)
							}
						},
						onOpen: {
							_actionMenuApp = nil
							_actionMenuAnchor = .zero
							if let id = menuApp.base.identifier {
								UIApplication.openApp(with: id)
							}
						},
						onExport: {
							_dismissActionMenuThen {
								_selectedInstallAppPresenting = AnyApp(base: menuApp.base, archive: true)
							}
						},
						onShowDylibs: {
							_dismissActionMenuThen {
								_selectedAppDylibsPresenting = AnyApp(base: menuApp.base)
							}
						},
						onGetInfo: {
							_dismissActionMenuThen {
								_selectedInfoAppPresenting = AnyApp(base: menuApp.base)
							}
						},
						onDelete: {
							let app = menuApp.base
							_actionMenuApp = nil
							_actionMenuAnchor = .zero
							Storage.shared.deleteApp(for: app)
						},
						onDismiss: {
							_actionMenuApp = nil
							_actionMenuAnchor = .zero
						}
					)
				}
			}
    }
}

extension LibraryView {
	private func _hidesLibrarySeparator(index: Int, app: AppInfoPresentable, previous: AppInfoPresentable?) -> Visibility {
		if index == 0 { return .hidden }
		if _actionMenuApp?.base.uuid == app.uuid { return .hidden }
		if let previous, _actionMenuApp?.base.uuid == previous.uuid { return .hidden }
		return .automatic
	}

	private func _dismissActionMenuThen(_ action: @escaping () -> Void) {
		_actionMenuApp = nil
		_actionMenuAnchor = .zero
		DispatchQueue.main.async(execute: action)
	}

    @ViewBuilder
    private func _importActions() -> some View {
        Button(.localized("Import from Files"), systemImage: "folder") {
            _isImportingPresenting = true
        }
        Button(.localized("Import from URL"), systemImage: "globe") {
            _isDownloadingPresenting = true
        }
    }
}


// MARK: - Extension: View (Edit Mode Functions)
extension LibraryView {
	private func _bulkDeleteSelectedApps() {
		let appsToDelete = _selectedApps
		
		withAnimation(.easeInOut(duration: 0.5)) {
			for appUUID in appsToDelete {
				if let signedApp = _signedApps.first(where: { $0.uuid == appUUID }) {
					Storage.shared.deleteApp(for: signedApp)
				} else if let importedApp = _importedApps.first(where: { $0.uuid == appUUID }) {
					Storage.shared.deleteApp(for: importedApp)
				}
			}
		}
		
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
			_selectedApps.removeAll()
		}
	}
}
