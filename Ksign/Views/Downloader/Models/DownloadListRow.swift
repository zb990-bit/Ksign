import Foundation

/// File-backed rows keep the same identity when they switch from importing to finished.
enum DownloadListRow: Identifiable {
    case store(Download, rowID: String)
    case ipaActive(DownloadItem)
    case finished(DownloadItem)

    var id: String {
        switch self {
        case .store(_, let rowID):
            return rowID
        case .ipaActive(let item):
            return "ipa:\(item.id.uuidString)"
        case .finished(let item):
            return Self.fileID(item.localPath)
        }
    }

    var selectionId: String { id }

    var isDeletable: Bool {
        if case .store(let download, _) = self { return !download.isHandlingPackage }
        return true
    }

    static func rows(downloads: [Download], activeItems: [DownloadItem], finishedItems: [DownloadItem]) -> [Self] {
        // Capture the ID for this snapshot; an older row must not change its ID when its task lands on disk.
        let storeRows = downloads.filter { !$0.isTerminal }.map {
            Self.store($0, rowID: $0.savedFileURL.map(Self.fileID) ?? "store:\($0.id)")
        }
        let rows = storeRows
            + activeItems.map(Self.ipaActive)
            + finishedItems.map(Self.finished)
        var seen = Set<String>()
        // The active import wins only for the exact saved path. Other files retain their own rows.
        return rows.filter { seen.insert($0.id).inserted }
    }

    private static func fileID(_ url: URL) -> String {
        "file:\(url.standardizedFileURL.path)"
    }
}
