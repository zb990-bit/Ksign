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
            if item.isFinished {
                Image(systemName: "doc.zipper")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            } else {
                if #available(iOS 17.0, *), !item.isPaused {
                    Image(systemName: "arrow.down.document")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                        .symbolEffect(.pulse)
                } else {
                    Image(systemName: "arrow.down.document")
                        .font(.title3)
                        .foregroundColor(.accentColor)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.body)
                    .lineLimit(1)
                
                Text(item.isFinished ? item.formattedFileSize : item.progressText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            
            Spacer()
            
            if !item.isFinished {
                ZStack {
                    Circle()
                        .trim(from: 0, to: item.progress)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 28, height: 28)
                        .animation(.smooth, value: item.progress)

                    Image(systemName: controlIconName)
                        .foregroundStyle(.tint)
                        .font(.caption).bold()
                }
                .onTapGesture {
                    if item.progress <= 0.75 {
                        pauseOrResumeItem?(item)
                    }
                }
                .buttonStyle(.plain)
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
    
    private var controlIconName: String {
        if item.progress >= 0.75 { return "archivebox" }
        return item.isPaused ? "play.fill" : "pause.fill"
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
//    let app: ASRepository.App
    
    private var controlIconName: String {
        if download.overallProgress >= 0.75 { return "archivebox" }
        return download.isPaused ? "play.fill" : "pause.fill"
    }
    
    var body: some View {
        HStack(spacing: 10) {
            if #available(iOS 17.0, *), !download.isPaused {
                Image(systemName: download.unpackageProgress > 0 ? "doc.zipper" : "arrow.down.document")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                    .symbolEffect(.pulse)
            } else {
                Image(systemName: download.unpackageProgress > 0 ? "doc.zipper" : "arrow.down.document")
                    .font(.title3)
                    .foregroundColor(.accentColor)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            
            VStack(alignment: .leading, spacing: 1) {
                Text(download.fileName)
                    .font(.body)
                    .lineLimit(1)
                    .id(download.id + "-name")
                
                Text(download.progressText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .id(download.id + "-progress-\(download.progressText)")
            }
            
            Spacer()
            ZStack {
                Circle()
                    .trim(from: 0, to: download.overallProgress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 28, height: 28)
                    .animation(.smooth, value:  download.overallProgress)

                Image(systemName: controlIconName)
                    .foregroundStyle(.tint)
                    .font(.caption).bold()
                }
                .onTapGesture {
                    if download.overallProgress <= 0.75 {
                        if download.isPaused {
                            DownloadManager.shared.resumeDownload(download)
                        } else {
                            DownloadManager.shared.pauseDownload(download)
                        }
                    }
                }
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
