//
//  DownloadItemRow.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import AltSourceKit

// Download Item Row
struct DownloadItemRow: View {
    let item: DownloadItem
    @Binding var shareItems: [Any]
    var importIpaToLibrary: (DownloadItem) -> Void
    var exportToFiles: (DownloadItem) -> Void
    var deleteItem: (DownloadItem) -> Void
    var pauseOrResumeItem: ((DownloadItem) -> Void)?

    @State private var showingConfirmationDialog = false

    init(
        item: DownloadItem,
        shareItems: Binding<[Any]>,
        importIpaToLibrary: @escaping (DownloadItem) -> Void,
        exportToFiles: @escaping (DownloadItem) -> Void,
        deleteItem: @escaping (DownloadItem) -> Void,
        pauseOrResumeItem: ((DownloadItem) -> Void)? = nil
    ) {
        self.item = item
        self._shareItems = shareItems
        self.importIpaToLibrary = importIpaToLibrary
        self.exportToFiles = exportToFiles
        self.deleteItem = deleteItem
        self.pauseOrResumeItem = pauseOrResumeItem
    }
    
    var body: some View {
        HStack(spacing: 10) {
            DownloadRowLeadingIcon(
                systemName: item.isFinished ? "doc.zipper" : "arrow.down.document",
                pulsing: !item.isFinished && !item.isPaused
            )
            
            if item.isFinished {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.body)
                        .lineLimit(1)
                    Text(item.formattedFileSize)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            } else {
                DownloadProgressContent(
                    title: item.title,
                    progress: item.progress,
                    sizeText: item.sizeProgressText,
                    statusText: item.statusLabel,
                    statusTint: item.isPaused ? DownloadProgressStyle.accent : .secondary,
                    canTogglePause: item.progress <= 0.75,
                    onTogglePause: { pauseOrResumeItem?(item) }
                )
            }
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onTapGesture {
            if item.isFinished {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()
                showingConfirmationDialog = true
            }
        }
        .confirmationDialog(
            item.title,
            isPresented: $showingConfirmationDialog,
            titleVisibility: .visible
        ) {
            fileConfirmationDialogButtons()
        }
        .contextMenu {
            fileConfirmationDialogButtons()
        }
        .swipeActions(edge: .trailing) {
            swipeActions()
        }
    }
    
    @ViewBuilder
    private func fileConfirmationDialogButtons() -> some View {
        Button {
            shareItems = [item.localPath]
            UIActivityViewController.show(activityItems: shareItems)
        } label: {
            Label(.localized("Share"), systemImage: "square.and.arrow.up")
        }
        
        if IPADownloadManager.isIPAFile(item.localPath) {
            Button {
                importIpaToLibrary(item)
            } label: {
                Label(.localized("Import to Library"), systemImage: "square.grid.2x2.fill")
            }
        }
        
        Button {
            exportToFiles(item)
        } label: {
            Label(.localized("Export to Files App"), systemImage: "square.and.arrow.up.fill")
        }
        
        Button(role: .destructive) {
            deleteItem(item)
        } label: {
            Label(.localized("Delete"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private func swipeActions() -> some View {
        Button(role: .destructive) {
            withAnimation {
                deleteItem(item)
            }
        } label: {
            Label(.localized("Delete"), systemImage: "trash")
        }

        if IPADownloadManager.isIPAFile(item.localPath) {
            Button(role: .cancel) {
                importIpaToLibrary(item)
            } label: {
                Label(.localized("Import"), systemImage: "square.grid.2x2.fill")
            }
        }
    }
}


struct AppStoreDownloadItemRow: View {
    @ObservedObject var download: Download
    
    private var canTogglePause: Bool {
        download.unpackageProgress <= 0 && download.overallProgress <= 0.75
    }
    
    private var statusTint: Color {
        if download.isPaused { return DownloadProgressStyle.accent }
        if download.unpackageProgress > 0 { return .secondary }
        return .secondary
    }
    
    var body: some View {
        HStack(spacing: 10) {
            DownloadRowLeadingIcon(
                systemName: download.unpackageProgress > 0 ? "doc.zipper" : "arrow.down.document",
                pulsing: !download.isPaused && download.unpackageProgress <= 0
            )
            
            DownloadProgressContent(
                title: download.fileName,
                progress: download.displayProgress,
                sizeText: download.sizeProgressText,
                statusText: download.statusLabel,
                statusTint: statusTint,
                canTogglePause: canTogglePause,
                onTogglePause: {
                    if download.isPaused {
                        DownloadManager.shared.resumeDownload(download)
                    } else {
                        DownloadManager.shared.pauseDownload(download)
                    }
                }
            )
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                DownloadManager.shared.cancelDownload(download)
            } label: {
                Label(.localized("Delete"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Shared progress chrome (图二横向条 + 尺寸/状态)

private enum DownloadProgressStyle {
    /// 图二橙色进度
    static let accent = Color(red: 1.0, green: 0.584, blue: 0.0)
    static let track = Color(red: 0.90, green: 0.88, blue: 0.85)
    static let barHeight: CGFloat = 3
}

private struct DownloadRowLeadingIcon: View {
    let systemName: String
    let pulsing: Bool
    
    var body: some View {
        Group {
            if #available(iOS 17.0, *), pulsing {
                Image(systemName: systemName)
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .symbolEffect(.pulse)
            } else {
                Image(systemName: systemName)
                    .font(.title3)
                    .foregroundColor(.accentColor)
            }
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
    }
}

private struct DownloadProgressContent: View {
    let title: String
    let progress: Double
    let sizeText: String
    let statusText: String
    let statusTint: Color
    let canTogglePause: Bool
    let onTogglePause: () -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.body)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DownloadProgressStyle.track)
                    Capsule()
                        .fill(DownloadProgressStyle.accent)
                        .frame(width: max(0, geo.size.width * min(max(progress, 0), 1)))
                        .animation(.easeOut(duration: 0.2), value: progress)
                }
            }
            .frame(height: DownloadProgressStyle.barHeight)
            
            HStack(alignment: .center, spacing: 8) {
                Text(sizeText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                
                Spacer(minLength: 4)
                
                Text(statusText)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(statusTint)
                    .lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard canTogglePause else { return }
                        let generator = UIImpactFeedbackGenerator(style: .light)
                        generator.impactOccurred()
                        onTogglePause()
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Display helpers

private extension DownloadItem {
    var sizeProgressText: String {
        "\(bytesDownloaded.formattedByteCount) / \(totalBytes.formattedByteCount)"
    }
    
    var statusLabel: String {
        if isPaused { return "已暂停" }
        return "\(Int(progress * 100))%"
    }
}

private extension Download {
    var displayProgress: Double {
        if unpackageProgress > 0 { return unpackageProgress }
        return progress
    }
    
    var sizeProgressText: String {
        if unpackageProgress > 0 {
            return "解压中"
        }
        return "\(bytesDownloaded.formattedByteCount) / \(totalBytes.formattedByteCount)"
    }
    
    var statusLabel: String {
        if isPaused { return "已暂停" }
        if unpackageProgress > 0 {
            return "\(Int(unpackageProgress * 100))%"
        }
        return "\(Int(progress * 100))%"
    }
}
