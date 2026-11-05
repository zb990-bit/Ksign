//
//  SourceAppsView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

// MARK: - Extension: View (Enil)
extension SourceAppsView {
    enum SortOption: String, CaseIterable {
        case `default` = "default"
        case name
        case date
        
        var displayName: String {
            switch self {
            case .default:  .localized("Default")
            case .name:     .localized("Name")
            case .date:     .localized("Date")
            }
        }
    }
}

// MARK: - View
struct SourceAppsView: View {
    // 默认按更新日期排序（新→旧：ascending=false）
    @AppStorage("Feather.sortOptionRawValue") private var _sortOptionRawValue: String = SortOption.date.rawValue
    @AppStorage("Feather.sortAscending") private var _sortAscending: Bool = false
    @AppStorage("Feather.sortMigratedToDate") private var _sortMigratedToDate: Bool = false
    @AppStorage("Feather.sortMigratedNewestFirst") private var _sortMigratedNewestFirst: Bool = false
    
    @State private var _sortOption: SortOption = .date
    @State private var _selectedRoute: SourceAppRoute?
    
    @State var isLoading = true
    @State var hasLoadedOnce = false
    @State private var _searchText = ""
    var fromAppStore: Bool = false
    
    private var _navigationTitle: String {
        if fromAppStore {
            return .localized("App Store")
        } else if object.count == 1 {
            return object[0].name ?? .localized("Unknown")
        } else {
            return .localized("%lld Sources", arguments: object.count)
        }
    }
    
    var object: [AltSource]
    @ObservedObject var viewModel: SourcesViewModel
    @State private var _sources: [ASRepository]?
    
    @FetchRequest(
        entity: AltSource.entity(),
        sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
        animation: .snappy
    ) private var _allSources: FetchedResults<AltSource>
    
    // MARK: Body
    var body: some View {
        ZStack {
            if
                let _sources,
                !_sources.isEmpty
            {
                SourceAppsTableRepresentableView(
                    sources: _sources,
                    searchText: $_searchText,
                    sortOption: $_sortOption,
                    sortAscending: $_sortAscending,
                    onSelect: { self._selectedRoute = $0 },
                    onRefresh: {
                        await viewModel.fetchSources(_allSources, refresh: true)
                    },
                    isRefreshing: viewModel.isRefreshing,
                    // 进入商店由 AppstoreView 后台 refresh；此处不强制 contentOffset 动画
                    triggerAutoPull: false
                )
            } else {
                if #available(iOS 17, *) {
                    ContentUnavailableView {
                        ProgressView()
                        Label(.localized("Fetching..."), systemImage: "")
                    } description: {
                        Text(.localized("Stuck? Check if you have any sources added."))
                    }
                }
                else { ProgressView() }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            _refreshBanner
        }
        // 给 UIKit 列表额外底边，减少悬浮 Tab 穿透
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: 0)
        }
        .navigationTitle(_navigationTitle)
        .searchable(text: $_searchText, placement: .platform())
        .toolbarTitleMenu {
            if
                let _sources,
                _sources.count == 1
            {
                if let url = _sources[0].website {
                    Button(.localized("Visit Website"), systemImage: "globe") {
                        UIApplication.open(url)
                    }
                }
                
                if let url = _sources[0].patreonURL {
                    Button(.localized("Visit Patreon"), systemImage: "dollarsign.circle") {
                        UIApplication.open(url)
                    }
                }
            }
            
            Divider()
            
            Button(.localized("Copy"), systemImage: "doc.on.doc") {
                UIPasteboard.general.string = object.map {
                    $0.sourceURL!.absoluteString
                }.joined(separator: "\n")
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
        .toolbar {
            if fromAppStore {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        Text(.localized("Sources"))
                    }
                }
            }
            
            NBToolbarButton(
                systemImage: "arrow.trianglehead.2.counterclockwise.rotate.90",
                style: .icon,
                placement: .topBarTrailing
            ) {
                Task {
                    await viewModel.fetchSources(_allSources, refresh: true)
                }
            }
            
            NBToolbarMenu(
                systemImage: "line.3.horizontal.decrease",
                style: .icon,
                placement: .topBarTrailing
            ) {
                _sortActions()
            }
        }
        .onAppear {
            _migrateDefaultSortIfNeeded()
            _load()
            hasLoadedOnce = true
            _sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .date
        }
        .onChange(of: object.map(\.objectID)) { _ in
            _load()
            Task { await viewModel.fetchSources(object, refresh: true) }
        }
        .onChange(of: viewModel.contentRevision) { _ in
            _load()
        }
        .onChange(of: viewModel.sources.count) { _ in
            _load()
        }
        .onChange(of: _sortOption) { newValue in
            _sortOptionRawValue = newValue.rawValue
        }
        .navigationDestinationIfAvailable(item: $_selectedRoute) { route in
            SourceAppsDetailView(source: route.source, app: route.app)
        }
        
    }
    
    @ViewBuilder
    private var _refreshBanner: some View {
        // 仅展示「最后更新」；刷新中交给 UIRefreshControl，避免与搜索栏/下拉双重叠加
        if !viewModel.isRefreshing, let last = viewModel.lastUpdatedAt {
            HStack(spacing: 8) {
                Text(Self._lastUpdatedText(last))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemBackground))
        }
    }
    
    private static func _lastUpdatedText(_ date: Date) -> String {
        let cal = Calendar.current
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let hm = time.string(from: date)
        if cal.isDateInToday(date) {
            return .localized("Last update: Today %@", arguments: hm)
        }
        if cal.isDateInYesterday(date) {
            return .localized("Last update: Yesterday %@", arguments: hm)
        }
        let day = DateFormatter()
        day.dateStyle = .medium
        day.timeStyle = .none
        return .localized("Last update: %@ %@", arguments: day.string(from: date), hm)
    }
    
    private func _migrateDefaultSortIfNeeded() {
        if !_sortMigratedToDate {
            if _sortOptionRawValue == SortOption.default.rawValue {
                _sortOptionRawValue = SortOption.date.rawValue
            }
            _sortMigratedToDate = true
        }
        // 日期排序默认新→旧
        if !_sortMigratedNewestFirst {
            if _sortOptionRawValue == SortOption.date.rawValue {
                _sortAscending = false
            }
            _sortMigratedNewestFirst = true
        }
    }
    
    private func _load() {
        isLoading = true
        var loadedSources = object.compactMap { viewModel.repository(for: $0) }
        // 首次加源：Core Data FetchRequest 可能晚于 applyPreloaded；应用商店回退读 Storage，避免空白到杀进程
        if loadedSources.isEmpty, fromAppStore, !viewModel.sources.isEmpty {
            loadedSources = Storage.shared.getSources().compactMap { viewModel.repository(for: $0) }
        }
        _sources = loadedSources.isEmpty ? nil : loadedSources
        withAnimation(.easeIn(duration: 0.2)) {
            isLoading = false
        }
    }
    
    struct SourceAppRoute: Identifiable, Hashable {
        let source: ASRepository
        let app: ASRepository.App
        let id: String = UUID().uuidString
    }
}

// MARK: - Extension: View (Sort)
extension SourceAppsView {
    @ViewBuilder
    private func _sortActions() -> some View {
        Section(.localized("Filter by")) {
            ForEach(SortOption.allCases, id: \.displayName) { opt in
                _sortButton(for: opt)
            }
        }
    }
    
    private func _sortButton(for option: SortOption) -> some View {
        Button {
            if _sortOption == option {
                _sortAscending.toggle()
            } else {
                _sortOption = option
                // 日期默认新→旧；名称/默认仍升序
                _sortAscending = (option != .date)
            }
        } label: {
            HStack {
                Text(option.displayName)
                Spacer()
                if _sortOption == option {
                    Image(systemName: _sortAscending ? "chevron.up" : "chevron.down")
                }
            }
        }
    }
}

import SwiftUI

extension View {
    @ViewBuilder
    func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        if #available(iOS 17, *) {
            self.navigationDestination(item: item, destination: destination)
        } else {
            self
        }
    }
}
