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

struct DownloaderView: View {
    @ObservedObject private var downloadManager = IPADownloadManager.shared
    /// 必须用 ObservedObject：StateObject + 单例在部分系统上订阅不稳定，列表会偶发空白
    @ObservedObject private var libraryManager = DownloadManager.shared
    
    @State private var selectedItem: DownloadItem?
    @State private var webViewURL: URL?
    @State private var shareItems: [Any] = []
    @State private var showDocumentPicker = false
    @State private var fileToExport: URL?
    /// 仅在解压结束时重建，避免每次 downloads.count 变化整表销毁导致进度卡闪/空白
    @State private var listEpoch = UUID()
    /// 不用系统 EditButton/EditMode：在此页易与列表脱节（表现为只亮勾、无多选圈）
    @State private var isEditing = false
    @State private var selectedIds: Set<String> = []
    @State private var rowFrames: [String: CGRect] = [:]
    @State private var dragSelectMode: Bool? = nil

    /// 解压中的 IPA 已落在 Downloads 目录时，不要再当「已完成」重复显示一行
    private var finishedItemsExcludingActive: [DownloadItem] {
        let activePaths = Set(
            libraryManager.downloads.compactMap { $0.savedFileURL?.standardizedFileURL.path }
        )
        let activeBases = Set(
            libraryManager.downloads.compactMap { download -> String? in
                let name = download.savedFileURL?.lastPathComponent ?? download.fileName
                let base = ((name as NSString).deletingPathExtension as String)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                return base.isEmpty ? nil : base
            }
        )
        var seenPaths = Set<String>()
        var result: [DownloadItem] = []
        for item in downloadManager.finishedItems {
            let path = item.localPath.standardizedFileURL.path
            guard seenPaths.insert(path).inserted else { continue }
            if activePaths.contains(path) { continue }
            let base = ((item.localPath.lastPathComponent as NSString).deletingPathExtension as String)
                .lowercased()
            if activeBases.contains(base) { continue }
            if let stripped = Self._stripNumericSuffix(base), activeBases.contains(stripped) {
                continue
            }
            result.append(item)
        }
        return result
    }
    
    private static func _stripNumericSuffix(_ base: String) -> String? {
        guard let range = base.range(of: #"_(\d+)$"#, options: .regularExpression) else { return nil }
        let stripped = String(base[..<range.lowerBound])
        return stripped.isEmpty ? nil : stripped
    }

    var body: some View {
        NBNavigationView(.localized("Downloads"), displayMode: .inline) {
            List {
                // 不分「下载中 / 已下载」：进行中的在前，已完成的在后
                // 不用 enumerated()：低系统上 id 冲突时易出现「同名重复行」。
                ForEach(libraryManager.downloads) { download in
                    AppStoreDownloadItemRow(
                        download: download,
                        isEditing: isEditing,
                        selectedIds: $selectedIds
                    )
                    .id(download.id)
                    .listDragSelectFrame(id: download.id, frames: $rowFrames)
                    .listRowSeparator(
                        download.id == libraryManager.downloads.first?.id ? .hidden : .automatic,
                        edges: .top
                    )
                }
                ForEach(downloadManager.activeItems) { item in
                    DownloadItemRow(
                        item: item,
                        shareItems: $shareItems,
                        importIpaToLibrary: { item in importIpaToLibrary(item) },
                        exportToFiles: { item in exportToFiles(item) },
                        deleteItem: { item in deleteItem(item) },
                        pauseOrResumeItem: { item in pauseOrResumeItem(item) },
                        isEditing: isEditing,
                        selectedIds: $selectedIds
                    )
                    .id(item.id)
                    .listDragSelectFrame(id: item.id.uuidString, frames: $rowFrames)
                    .listRowSeparator(
                        (libraryManager.downloads.isEmpty
                         && item.id == downloadManager.activeItems.first?.id) ? .hidden : .automatic,
                        edges: .top
                    )
                }
                ForEach(finishedItemsExcludingActive) { item in
                    DownloadItemRow(
                        item: item,
                        shareItems: $shareItems,
                        importIpaToLibrary: { item in importIpaToLibrary(item) },
                        exportToFiles: { item in exportToFiles(item) },
                        deleteItem: { item in deleteItem(item) },
                        isEditing: isEditing,
                        selectedIds: $selectedIds
                    )
                    .id(item.id)
                    .listDragSelectFrame(id: item.id.uuidString, frames: $rowFrames)
                    .listRowSeparator(
                        (libraryManager.downloads.isEmpty
                         && downloadManager.activeItems.isEmpty
                         && item.id == finishedItemsExcludingActive.first?.id) ? .hidden : .automatic,
                        edges: .top
                    )
                }
            }
            .id("\(listEpoch.uuidString)-\(isEditing)")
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
                if finishedItemsExcludingActive.isEmpty && downloadManager.activeItems.isEmpty && libraryManager.downloads.isEmpty {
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
                        .disabled(selectedIds.isEmpty)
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
                downloadManager.loadDownloadedIPAs()
                libraryManager.reconcileCompletedDownloads()
            }
            // 进行中任务只刷新已完成 IPA 扫描，勿重建 List（否则偶发空白）
            .onChange(of: libraryManager.downloads.count) { _ in
                downloadManager.loadDownloadedIPAs()
            }
            .onChange(of: downloadManager.finishedItems.count) { _ in
                listEpoch = UUID()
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
    func _refreshDownloadList() {
        downloadManager.loadDownloadedIPAs()
        listEpoch = UUID()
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
            // 与软件源/网页下载同一套：下载中进度 + 完成后自动导入资料库
            _ = libraryManager.startDownload(
                from: validUrl,
                id: "FeatherManualDownload_\(UUID().uuidString)"
            )
        } else {
            // 网盘页 / 直链 zip 等：先进 WebView；真正文件由 MIME 拦截后写入 Downloads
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
                        message: .localized("Whoops!, something went wrong when extracting the file. \nMaybe try switching the extraction library in the settings?"),
                    )
                }
                if let index = libraryManager.getDownloadIndex(by: download.id) {
                    libraryManager.downloads.remove(at: index)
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
            // 同步应用商店「完成」→「获取」
            libraryManager.clearCompleted(matchingFileName: item.localPath.lastPathComponent)
            
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                if let index = downloadManager.downloadItems.firstIndex(where: { $0.id == item.id }) {
                    downloadManager.downloadItems.remove(at: index)
                }
            }
        } catch {
            UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
        }
    }
    
    func _bulkDeleteSelected() {
        let ids = selectedIds
        guard !ids.isEmpty else { return }
        
        // 进行中的商店/手动下载任务
        for download in libraryManager.downloads where ids.contains(download.id) {
            libraryManager.cancelDownload(download)
        }
        
        // IPADownloadManager 活动 + 已完成文件
        let items = downloadManager.downloadItems.filter { ids.contains($0.id.uuidString) }
        for item in items {
            deleteItem(item)
        }
        
        selectedIds.removeAll()
        dragSelectMode = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
} 
