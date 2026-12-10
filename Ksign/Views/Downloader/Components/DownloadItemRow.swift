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
    var isEditing: Bool = false
    @Binding var selectedIds: Set<String>
    /// 统一列表行 id（如 file:/path）；为空则回退 UUID
    var selectionIdOverride: String? = nil

    @State private var showingConfirmationDialog = false

    init(
        item: DownloadItem,
        shareItems: Binding<[Any]>,
        importIpaToLibrary: @escaping (DownloadItem) -> Void,
        exportToFiles: @escaping (DownloadItem) -> Void,
        deleteItem: @escaping (DownloadItem) -> Void,
        pauseOrResumeItem: ((DownloadItem) -> Void)? = nil,
        isEditing: Bool = false,
        selectedIds: Binding<Set<String>> = .constant([]),
        selectionId: String? = nil
    ) {
        self.item = item
        self._shareItems = shareItems
        self.importIpaToLibrary = importIpaToLibrary
        self.exportToFiles = exportToFiles
        self.deleteItem = deleteItem
        self.pauseOrResumeItem = pauseOrResumeItem
        self.isEditing = isEditing
        self._selectedIds = selectedIds
        self.selectionIdOverride = selectionId
    }
    
    private var selectionId: String { selectionIdOverride ?? item.id.uuidString }
    
    private var isSelected: Bool { selectedIds.contains(selectionId) }
    
    private var leadingKind: DownloadRowIconKind {
        if item.isFinished { return .finished }
        if item.isPaused { return .paused }
        return .downloading
    }
    
    var body: some View {
        HStack(spacing: 10) {
            if isEditing {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? .accentColor : .secondary)
                    .font(.title3)
                    .frame(width: 28, alignment: .center)
            }
            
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
                    isPaused: item.isPaused
                )
            }
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onTapGesture {
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
            if isEditing {
                _toggleSelection()
            } else if item.isFinished {
                showingConfirmationDialog = true
            } else {
                // 点击整行：暂停 / 继续
                pauseOrResumeItem?(item)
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
            if !isEditing {
                fileConfirmationDialogButtons()
            }
        }
        .swipeActions(edge: .trailing) {
            if !isEditing {
                swipeActions()
            }
        }
    }
    
    private func _toggleSelection() {
        if isSelected {
            selectedIds.remove(selectionId)
        } else {
            selectedIds.insert(selectionId)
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
    var isEditing: Bool = false
    @Binding var selectedIds: Set<String>
    var selectionIdOverride: String? = nil
    
    init(
        download: Download,
        isEditing: Bool = false,
        selectedIds: Binding<Set<String>> = .constant([]),
        selectionId: String? = nil
    ) {
        self.download = download
        self.isEditing = isEditing
        self._selectedIds = selectedIds
        self.selectionIdOverride = selectionId
    }
    
    private var selectionId: String { selectionIdOverride ?? "store:\(download.id)" }
    
    private var isSelected: Bool { selectedIds.contains(selectionId) }
    
    private var leadingKind: DownloadRowIconKind {
        if download.isResolvingShare { return .resolving }
        if download.isHandlingPackage { return .extracting }
        if download.isPaused { return .paused }
        return .downloading
    }
    
    private var statusTint: Color {
        download.isPaused ? DownloadProgressStyle.accent : .secondary
    }
    
    var body: some View {
        if !download.isTerminal {
            activeContent
        }
    }

    private var activeContent: some View {
        HStack(spacing: 10) {
            if isEditing && !download.isHandlingPackage {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(isSelected ? .accentColor : .secondary)
                    .font(.title3)
                    .frame(width: 28, alignment: .center)
            }
            
            DownloadRowLeadingBadge(kind: leadingKind)
            
            DownloadProgressContent(
                title: download.listDisplayTitle,
                progress: download.displayProgress,
                sizeText: download.sizeProgressText,
                statusText: download.statusLabel,
                statusTint: statusTint,
                isPaused: download.isPaused,
                showsPlaybackIcon: !download.isHandlingPackage && !download.isResolvingShare
            )
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onTapGesture {
            // 解压中不可打断；其余点击整行切换暂停/继续。
            guard !download.isHandlingPackage else { return }
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
            if isEditing {
                if isSelected {
                    selectedIds.remove(selectionId)
                } else {
                    selectedIds.insert(selectionId)
                }
                return
            }
            guard !download.isResolvingShare else { return }
            if download.isPaused {
                DownloadManager.shared.resumeDownload(download)
            } else {
                DownloadManager.shared.pauseDownload(download)
            }
        }
        .swipeActions(edge: .trailing) {
            if !isEditing && !download.isHandlingPackage {
                Button(role: .destructive) {
                    DownloadManager.shared.cancelDownload(download)
                } label: {
                    Label(.localized("Delete"), systemImage: "trash")
                }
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
    case resolving
    case finished
    
    /// iOS 16 可用符号（勿用 arrow.down.document，iOS 17+ 才会显示）
    var systemName: String {
        switch self {
        case .downloading: return "arrow.down.circle.fill"
        case .paused: return "pause.circle.fill"
        case .extracting: return "archivebox.fill"
        case .resolving: return "arrow.triangle.2.circlepath"
        case .finished: return "doc.fill"
        }
    }
    
    var tint: Color {
        switch self {
        case .paused: return DownloadProgressStyle.accent
        case .downloading, .extracting, .resolving, .finished: return .accentColor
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
    let isPaused: Bool
    var showsPlaybackIcon = true
    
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
                
                // 状态提示；真正暂停/继续由整行点击触发
                HStack(spacing: 4) {
                    if showsPlaybackIcon {
                        Image(systemName: isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 9, weight: .bold))
                    }
                    Text(statusText)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundColor(statusTint)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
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
        if isResolvingShare { return 0 }
        if isHandlingPackage { return unpackageProgress }
        return progress
    }
    
    var sizeProgressText: String {
        if isResolvingShare { return progressText }
        if isHandlingPackage { return packageStatusText }
        return "\(bytesDownloaded.formattedByteCount) / \(totalBytes.formattedByteCount)"
    }
    
    var statusLabel: String {
        if isResolvingShare { return "" }
        if isPaused { return "已暂停" }
        if isHandlingPackage {
            return packagePhase == .extracting ? "\(Int(unpackageProgress * 100))%" : ""
        }
        return "\(Int(progress * 100))%"
    }
}
