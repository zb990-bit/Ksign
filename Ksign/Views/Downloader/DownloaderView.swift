//
//  DownloaderView.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import UniformTypeIdentifiers
import NimbleViews
import UIKit

/// 用统一数据源和稳定标识更新行，避免 iOS 16 上强制重建整张列表。
private enum DownloadListRow: Identifiable {
	case store(Download)
	case ipaActive(DownloadItem)
	case finished(DownloadItem)

	var id: String {
		switch self {
		case .store(let download):
			return "store:\(download.id)"
		case .ipaActive(let item):
			return "ipa:\(item.id.uuidString)"
		case .finished(let item):
			return "done:\(item.localPath.standardizedFileURL.path)"
		}
	}

	var selectionId: String { id }

	var isDeletable: Bool {
		if case .store(let download) = self { return !download.isHandlingPackage }
		return true
	}
}

struct DownloaderView: View {
	@ObservedObject private var downloadManager = IPADownloadManager.shared
	/// 必须用 ObservedObject：StateObject + 单例在部分系统上订阅不稳定，列表会偶发空白
	@ObservedObject private var libraryManager = DownloadManager.shared

	@State private var selectedItem: DownloadItem?
	@State private var webViewURL: URL?
	@State private var shareItems: [Any] = []
	@State private var showDocumentPicker = false
	@State private var fileToExport: URL?
	/// 不用系统 EditButton/EditMode：在此页易与列表脱节（表现为只亮勾、无多选圈）
	@State private var isEditing = false
	@State private var selectedIds: Set<String> = []
	@State private var rowFrames: [String: CGRect] = [:]
	@State private var dragSelectMode: Bool? = nil
	@State private var finishedReloadWorkItem: DispatchWorkItem?

	/// 进行中在前、已完成在后；每条 row id 全局唯一。
	private var listRows: [DownloadListRow] {
		var rows: [DownloadListRow] = []
		var seen = Set<String>()
		let processingPaths = Set(libraryManager.downloads.compactMap {
			$0.savedFileURL?.standardizedFileURL.path
		})

		for download in libraryManager.downloads {
			let row = DownloadListRow.store(download)
			guard seen.insert(row.id).inserted else { continue }
			rows.append(row)
		}
		for item in downloadManager.activeItems {
			let row = DownloadListRow.ipaActive(item)
			guard seen.insert(row.id).inserted else { continue }
			rows.append(row)
		}
		for item in downloadManager.finishedItems {
			// 只排除正在处理的那一个文件；同名或带编号的旧包仍可见。
			guard !processingPaths.contains(item.localPath.standardizedFileURL.path) else { continue }
			let row = DownloadListRow.finished(item)
			guard seen.insert(row.id).inserted else { continue }
			rows.append(row)
		}
		return rows
	}

	var body: some View {
		let rows = listRows
		NBNavigationView(.localized("Downloads"), displayMode: .inline) {
			List {
				ForEach(rows) { row in
					rowView(row)
						.background {
							if row.isDeletable {
								Color.clear.listDragSelectFrame(id: row.selectionId, frames: $rowFrames)
							}
						}
						.listRowSeparator(row.id == rows.first?.id ? .hidden : .automatic, edges: .top)
				}
			}
			.listStyle(.plain)
			.listSectionSeparator(.hidden, edges: .top)
			.environment(\.defaultMinListRowHeight, 40)
			.listDragSelect(
				isEnabled: isEditing,
				frames: $rowFrames,
				selectedIds: $selectedIds,
				dragMode: $dragSelectMode
			)
			.overlay {
				if rows.isEmpty {
					if #available(iOS 17, *) {
						ContentUnavailableView {
							Label(.localized("No downloaded IPAs"), systemImage: "square.and.arrow.down.fill")
						} description: {
							Text(.localized("Get started by downloading your first IPA file."))
						} actions: {
							Button {
								_addDownload()
							} label: {
								Text(.localized("Add Download")).bg()
							}
						}
					} else {
						VStack(spacing: 12) {
							Image(systemName: "square.and.arrow.down.fill")
								.font(.system(size: 40))
								.foregroundStyle(.secondary)
							Text(.localized("No downloaded IPAs"))
								.font(.headline)
							Text(.localized("Get started by downloading your first IPA file."))
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.center)
							Button {
								_addDownload()
							} label: {
								Text(.localized("Add Download")).bg()
							}
						}
						.padding()
					}
				}
			}
			.toolbar {
				ToolbarItem(placement: .topBarLeading) {
					Button {
						withAnimation(.default) {
							if isEditing {
								isEditing = false
								dragSelectMode = nil
								rowFrames.removeAll()
								selectedIds.removeAll()
							} else {
								rowFrames.removeAll()
								isEditing = true
							}
						}
					} label: {
						if isEditing {
							Image(systemName: "checkmark.circle.fill")
								.font(.title3)
						} else {
							Text(.localized("Edit"))
						}
					}
				}
				if isEditing {
					ToolbarItem(placement: .topBarTrailing) {
						Button {
							_bulkDeleteSelected()
						} label: {
							NBButton(.localized("Delete"), systemImage: "trash", style: .icon)
						}
						.disabled(!rows.contains { $0.isDeletable && selectedIds.contains($0.id) })
					}
				} else {
					NBToolbarButton(
						"Add",
						systemImage: "plus",
						placement: .topBarTrailing
					) {
						_addDownload()
					}
				}
			}
			.onAppear {
				_scheduleFinishedReload(immediate: true)
				libraryManager.reconcileCompletedDownloads()
			}
			.onDisappear {
				finishedReloadWorkItem?.cancel()
			}
			// 多任务连点时 count 连跳：防抖扫描已完成，且不再整表 .id 重建
			.onChange(of: libraryManager.downloads.count) { _ in
				_scheduleFinishedReload()
			}
			.onReceive(NotificationCenter.default.publisher(for: .featherDidFinishPackageHandling)) { _ in
				_refreshDownloadList()
			}
			.fullScreenCover(item: $webViewURL) { url in
				webViewSheet(url: url)
			}
			.sheet(isPresented: $showDocumentPicker) {
				documentPickerSheet
			}
		}
	}

	@ViewBuilder
	private func rowView(_ row: DownloadListRow) -> some View {
		switch row {
		case .store(let download):
			AppStoreDownloadItemRow(
				download: download,
				isEditing: isEditing,
				selectedIds: $selectedIds,
				selectionId: row.selectionId
			)
		case .ipaActive(let item):
			DownloadItemRow(
				item: item,
				shareItems: $shareItems,
				importIpaToLibrary: { item in importIpaToLibrary(item) },
				exportToFiles: { item in exportToFiles(item) },
				deleteItem: { item in deleteItem(item) },
				pauseOrResumeItem: { item in pauseOrResumeItem(item) },
				isEditing: isEditing,
				selectedIds: $selectedIds,
				selectionId: row.selectionId
			)
		case .finished(let item):
			DownloadItemRow(
				item: item,
				shareItems: $shareItems,
				importIpaToLibrary: { item in importIpaToLibrary(item) },
				exportToFiles: { item in exportToFiles(item) },
				deleteItem: { item in deleteItem(item) },
				isEditing: isEditing,
				selectedIds: $selectedIds,
				selectionId: row.selectionId
			)
		}
	}
}


// MARK: - Alert & Sheet Content
private extension DownloaderView {

	@ViewBuilder
	var actionSheetContent: some View {
		if let selectedItem = selectedItem {
			Button(.localized("Share")) {
				shareItem(selectedItem)
			}

			Button(.localized("Import to Library")) {
				importIpaToLibrary(selectedItem)
			}

			Button(.localized("Export to Files App")) {
				exportToFiles(selectedItem)
			}

			Button(.localized("Delete"), role: .destructive) {
				deleteItem(selectedItem)
			}

			Button(.localized("Cancel"), role: .cancel) {}
		}
	}

	func webViewSheet(url: URL) -> some View {
		WebViewSheet(url: url)
	}

	@ViewBuilder
	var documentPickerSheet: some View {
		if let fileURL = fileToExport {
			FileExporterRepresentableView(
				urlsToExport: [fileURL],
				asCopy: true,
				useLastLocation: false,
				onCompletion: { _ in
					showDocumentPicker = false
				}
			)
		}
	}

}

// MARK: - Action Handlers
private extension DownloaderView {
	func _scheduleFinishedReload(immediate: Bool = false) {
		finishedReloadWorkItem?.cancel()
		let work = DispatchWorkItem {
			downloadManager.loadDownloadedIPAs()
		}
		finishedReloadWorkItem = work
		if immediate {
			DispatchQueue.main.async(execute: work)
		} else {
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
		}
	}

	func _refreshDownloadList() {
		_scheduleFinishedReload(immediate: true)
	}

	func _addDownload() {
		UIAlertController.showAlertWithTextBox(
			title: .localized("Enter URL"),
			message: .localized("""
Enter a page URL, ITMS link, or a direct file URL (ipa / zip / deb and other common formats):
- https://example.com
- itms-services://?url=https://example.com
- https://example.com/app.ipa
- https://example.com/file.zip
"""),
			textFieldPlaceholder: .localized("https://example.com"),
			submit: .localized("OK"),
			cancel: .localized("Cancel"),
			onSubmit: { url in
				handleURLInput(url: url)
			}
		)
	}

	func handleURLInput(url: String) {
		guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

		var finalUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
		if !finalUrl.lowercased().hasPrefix("http://") && !finalUrl.lowercased().hasPrefix("https://") {
			finalUrl = "https://" + finalUrl
		}

		guard let validUrl = URL(string: finalUrl) else {
			UIAlertController.showAlertWithOk(title: .localized("Error"), message: .localized("Invalid URL format"))
			return
		}

		print(validUrl)

		if downloadManager.isIPAFile(validUrl) {
			_ = libraryManager.startDownload(
				from: validUrl,
				id: "FeatherManualDownload_\(UUID().uuidString)"
			)
		} else {
			print("validUrl: \(validUrl)")
			webViewURL = validUrl
		}
	}

	func shareItem(_ item: DownloadItem) {
		shareItems = [item.localPath]
		UIActivityViewController.show(activityItems: shareItems)
	}

	private func importIpaToLibrary(_ file: DownloadItem) {
		let id = "FeatherManualDownload_\(UUID().uuidString)"
		let download = self.libraryManager.startArchive(from: file.url, id: id)
		libraryManager.handlePachageFile(url: file.url, dl: download) { err in
			DispatchQueue.main.async {
				if (err != nil) {
					UIAlertController.showAlertWithOk(
						title: .localized("Error"),
						message: .localized("Whoops!, something went wrong when extracting the file. \nMaybe try switching the extraction library in the settings?")
					)
				}
			}
		}
	}

	func exportToFiles(_ item: DownloadItem) {
		fileToExport = item.localPath
		showDocumentPicker = true
	}

	func pauseOrResumeItem(_ item: DownloadItem) {
		if item.isPaused {
			downloadManager.resumeDownload(item)
		} else {
			downloadManager.pauseDownload(item)
		}
	}

	func deleteItem(_ item: DownloadItem) {
		if !item.isFinished {
			downloadManager.cancelDownload(item)
			return
		}

		do {
			try FileManager.default.removeItem(at: item.localPath)
			libraryManager.reconcileAfterDeletingDownload(named: item.localPath.lastPathComponent)

			withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
				let path = item.localPath.standardizedFileURL.path
				downloadManager.downloadItems.removeAll { $0.isFinished && $0.localPath.standardizedFileURL.path == path }
			}
		} catch {
			UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
		}
	}

	func _bulkDeleteSelected() {
		let ids = selectedIds
		guard !ids.isEmpty else { return }

		for row in listRows where row.isDeletable && ids.contains(row.id) {
			switch row {
			case .store(let download):
				libraryManager.cancelDownload(download)
			case .ipaActive(let item), .finished(let item):
				deleteItem(item)
			}
		}

		selectedIds.removeAll()
		dragSelectMode = nil
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
	}
}
