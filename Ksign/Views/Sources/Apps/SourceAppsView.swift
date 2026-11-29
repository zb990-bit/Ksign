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
    @State private var _showFilterSheet = false
    @State private var _selectedCategory: String? = nil
    @State private var _paymentFilter: SourceAppsPaymentFilter = .all
    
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
        animation: .default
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
                    categoryFilter: _selectedCategory,
                    paymentFilter: _paymentFilter,
                    onSelect: { self._selectedRoute = $0 },
                    onRefresh: {
                        await viewModel.fetchSources(_allSources, refresh: true)
                    },
                    isRefreshing: viewModel.isRefreshing,
                    // 进入商店由 AppstoreView 后台 refresh；此处不强制 contentOffset 动画
                    triggerAutoPull: false,
                    // 仅点进单个软件源时显示公告板；应用商店总览不动
                    showBulletin: !fromAppStore && object.count == 1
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
        // inline：标题与「最后更新」同排，避免大标题/searchable 在旧系统错位叠加
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $_searchText, placement: .platform())
        .toolbar {
            ToolbarItem(placement: .principal) {
                _navigationTitleRow()
            }
            
            if fromAppStore {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        Text(.localized("Sources"))
                    }
                }
            }
            
            // iOS 16+ 用 arrow.clockwise；旧符号 trianglehead… 在低版本不显示，高版本点按区域也易失效
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    let generator = UIImpactFeedbackGenerator(style: .light)
                    generator.impactOccurred()
                    Task {
                        let targets: [AltSource] = fromAppStore
                            ? Array(_allSources)
                            : object
                        await viewModel.fetchSources(targets, refresh: true)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .frame(minWidth: 36, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: "刷新"))
                .disabled(viewModel.isRefreshing)
            }
            
            NBToolbarButton(
                .localized("Filter"),
                style: .text,
                placement: .topBarTrailing
            ) {
                _showFilterSheet = true
            }
        }
        .sheet(isPresented: $_showFilterSheet) {
            SourceAppsFilterSheet(
                categories: _availableCategories,
                selectedCategory: $_selectedCategory,
                paymentFilter: $_paymentFilter,
                sortOption: $_sortOption,
                sortAscending: $_sortAscending
            )
        }
        .onAppear {
            _migrateDefaultSortIfNeeded()
            // 下载页删包后回到商店：立刻把「完成」收回「获取」
            DownloadManager.shared.reconcileCompletedDownloads()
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
        .modifier(SourceAppDetailNavigation(route: $_selectedRoute))
        
    }
    
    /// 导航栏旁紧凑文案（省略「最后更新」前缀，降低旧机与两侧按钮重叠风险）
    private static func _navLastUpdatedText(_ date: Date) -> String {
        let cal = Calendar.current
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let hm = time.string(from: date)
        if cal.isDateInToday(date) {
            return .localized("Today %@", arguments: hm)
        }
        if cal.isDateInYesterday(date) {
            return .localized("Yesterday %@", arguments: hm)
        }
        let day = DateFormatter()
        day.dateStyle = .short
        day.timeStyle = .none
        return "\(day.string(from: date)) \(hm)"
    }
    
    @ViewBuilder
    private func _navigationTitleRow() -> some View {
        HStack(spacing: 6) {
            Menu {
                if let _sources, _sources.count == 1 {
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
                    Divider()
                }
                Button(.localized("Copy"), systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = object.compactMap {
                        $0.sourceURL?.absoluteString
                    }.joined(separator: "\n")
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } label: {
                HStack(spacing: 3) {
                    Text(_navigationTitle)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            
            if let date = viewModel.lastUpdatedAt {
                Text(verbatim: Self._navLastUpdatedText(date))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(-1)
            }
        }
        // 限制宽度，避免与 leading/trailing（含刷新）叠字/抢点击
        .frame(maxWidth: UIScreen.main.bounds.width * 0.48)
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
        // 首次加源：Core Data FetchRequest 可能晚于 applyPreloaded；应用商店回退读 Storage / 内存缓存
        if loadedSources.isEmpty, fromAppStore, !viewModel.sources.isEmpty {
            loadedSources = Storage.shared.getSources().compactMap { viewModel.repository(for: $0) }
            if loadedSources.isEmpty {
                loadedSources = Array(viewModel.sources.values)
            }
        }
        let next: [ASRepository]? = loadedSources.isEmpty ? nil : loadedSources
        // Avoid reassigning equal sources on every tab onAppear (prevents table rebuild / icon flicker).
        if _sources != next {
            _sources = next
        }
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

// MARK: - Extension: View (Filter helpers)
extension SourceAppsView {
    /// 当前已加载应用的后台「类型」分类（去重）；不再回退成软件源名称。
    private var _availableCategories: [String] {
        let repos = _sources ?? []
        var seen = Set<String>()
        for repo in repos {
            for app in repo.apps {
                let raw = (app.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !raw.isEmpty else { continue }
                seen.insert(raw)
            }
        }
        let preferred = ASRepository.App.preferredCategoryOrder.filter { seen.contains($0) }
        let rest = seen.subtracting(preferred).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        return preferred + rest
    }
}

private struct SourceAppDetailNavigation: ViewModifier {
    @Binding var route: SourceAppsView.SourceAppRoute?
    
    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.navigationDestination(item: $route) { route in
                SourceAppsDetailView(source: route.source, app: route.app)
            }
        } else {
            content.background(
                NavigationLink(
                    destination: Group {
                        if let route {
                            SourceAppsDetailView(source: route.source, app: route.app)
                        }
                    },
                    isActive: Binding(
                        get: { route != nil },
                        set: { if !$0 { route = nil } }
                    )
                ) {
                    EmptyView()
                }
                .hidden()
            )
        }
    }
}
