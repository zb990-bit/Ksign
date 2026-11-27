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
    
    private var leadingKind: DownloadRowIconKind {
        if item.isFinished { return .finished }
        if item.isPaused { return .paused }
        return .downloading
    }
    
    var body: some View {
        HStack(spacing: 10) {
            DownloadRowLeadingBadge(kind: leadingKind)
            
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
                    showPauseControl: true,
                    isPaused: item.isPaused,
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
    
    /// 仅下载阶段可暂停；解压中不可打断
    private var canPause: Bool {
        download.unpackageProgress <= 0
    }
    
    private var leadingKind: DownloadRowIconKind {
        if download.unpackageProgress > 0 { return .extracting }
        if download.isPaused { return .paused }
        return .downloading
    }
    
    private var statusTint: Color {
        download.isPaused ? DownloadProgressStyle.accent : .secondary
    }
    
    var body: some View {
        HStack(spacing: 10) {
            DownloadRowLeadingBadge(kind: leadingKind)
            
            DownloadProgressContent(
                title: download.fileName,
                progress: download.displayProgress,
                sizeText: download.sizeProgressText,
                statusText: download.statusLabel,
                statusTint: statusTint,
                showPauseControl: canPause,
                isPaused: download.isPaused,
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

// MARK: - Shared progress chrome

private enum DownloadProgressStyle {
    static let accent = Color(red: 1.0, green: 0.584, blue: 0.0)
    static let track = Color(red: 0.90, green: 0.88, blue: 0.85)
    static let barHeight: CGFloat = 3
    static let badgeSize: CGFloat = 36
}

private enum DownloadRowIconKind {
    case downloading
    case paused
    case extracting
    case finished
    
    /// iOS 16 可用符号（勿用 arrow.down.document，iOS 17+ 才会显示）
    var systemName: String {
        switch self {
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .extracting: return "archivebox.fill"
        case .finished: return "doc.fill"
        }
    }
    
    var tint: Color {
        switch self {
        case .paused: return DownloadProgressStyle.accent
        case .extracting: return .accentColor
        case .downloading, .finished: return .accentColor
        }
    }
}

private struct DownloadRowLeadingBadge: View {
    let kind: DownloadRowIconKind
    
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(kind.tint.opacity(0.14))
            Image(systemName: kind.systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(kind.tint)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: DownloadProgressStyle.badgeSize, height: DownloadProgressStyle.badgeSize)
        .accessibilityHidden(true)
    }
}

private struct DownloadProgressContent: View {
    let title: String
    let progress: Double
    let sizeText: String
    let statusText: String
    let statusTint: Color
    let showPauseControl: Bool
    let isPaused: Bool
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
                
                if showPauseControl {
                    Button(action: {
                        let generator = UIImpactFeedbackGenerator(style: .light)
                        generator.impactOccurred()
                        onTogglePause()
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(isPaused ? "继续" : statusText)
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundColor(isPaused ? DownloadProgressStyle.accent : statusTint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(isPaused
                                      ? DownloadProgressStyle.accent.opacity(0.14)
                                      : Color.secondary.opacity(0.10))
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(statusText)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(statusTint)
                        .lineLimit(1)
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
