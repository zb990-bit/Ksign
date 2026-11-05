//
//  SourceAppsTableView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit

// MARK: - Representable
struct SourceAppsTableRepresentableView: UIViewRepresentable {
    var sources: [ASRepository]
    @Binding var searchText: String
    @Binding var sortOption: SourceAppsView.SortOption
    @Binding var sortAscending: Bool
    var onSelect: (SourceAppsView.SourceAppRoute) -> Void
    var onRefresh: (() async -> Void)? = nil
    var isRefreshing: Bool = false
    /// 进入页时自动弹出下拉刷新（仅触发一次由上层控制）
    var triggerAutoPull: Bool = false
    /// 「最后更新」文案；放 tableHeader，兼容旧系统 searchable 布局
    var lastUpdatedText: String? = nil
    
    func makeUIView(context: Context) -> UITableView {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.delegate = context.coordinator
        tableView.dataSource = context.coordinator
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "AppCell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "SectionHeader")
        // 让 cell 内「获取」按钮更容易收到点击
        tableView.delaysContentTouches = false
        tableView.canCancelContentTouches = true
        // 跟随系统安全区，避免底部悬浮 Tab 穿透遮挡列表
        tableView.contentInsetAdjustmentBehavior = .always
        tableView.insetsContentViewsToSafeArea = true
        
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refresh
        context.coordinator.onRefresh = onRefresh
        
        // 新旧系统均可点进详情（旧系统此前 allowsSelection=false 导致点击无反应）
        tableView.allowsSelection = true
        
        context.coordinator.rebuildTableHeader(
            on: tableView,
            lastUpdatedText: lastUpdatedText,
            sources: sources
        )
        
        tableView.alpha = 0
        
        UIView.transition(with: tableView,  duration: 0.5, options: [.transitionCrossDissolve], animations: {
            tableView.alpha = 1
        }, completion: nil)
        
        return tableView
    }
    
    func updateUIView(_ tableView: UITableView, context: Context) {
        context.coordinator.uiTableView = tableView
        context.coordinator.onRefresh = onRefresh
        
        let sourcesChanged = context.coordinator.sources != sources
        let searchChanged = context.coordinator.searchText != searchText
        let sortOptionChanged = context.coordinator.sortOption != sortOption
        let sortDirectionChanged = context.coordinator.sortAscending != sortAscending
        let lastUpdatedChanged = context.coordinator.lastUpdatedText != lastUpdatedText
        
        context.coordinator.sources = sources
        context.coordinator.searchText = searchText
        context.coordinator.sortOption = sortOption
        context.coordinator.sortAscending = sortAscending
        context.coordinator.lastUpdatedText = lastUpdatedText
        
        if sourcesChanged || searchChanged || sortOptionChanged || sortDirectionChanged {
            context.coordinator.invalidateCache()
        }
        
        if sourcesChanged || lastUpdatedChanged || tableView.tableHeaderView == nil {
            context.coordinator.rebuildTableHeader(
                on: tableView,
                lastUpdatedText: lastUpdatedText,
                sources: sources
            )
        }
        
        // 进入应用商店：后台刷新即可；避免手动改 contentOffset 导致部分系统卡死错位
        if triggerAutoPull, !context.coordinator.didAutoPull {
            context.coordinator.didAutoPull = true
            context.coordinator.handlePullToRefresh()
        }
        
        // 刷新结束：收起菊花并弹回顶部（修复部分系统不回弹）
        if !isRefreshing, tableView.refreshControl?.isRefreshing == true {
            context.coordinator.finishRefreshing(animated: true)
        }
        
        // 底部安全区：悬浮 Tab 栏下为列表留出空隙，避免穿透
        DispatchQueue.main.async {
            context.coordinator.applyBottomSafeInsetIfNeeded()
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(
            sources: sources,
            searchText: searchText,
            sortOption: sortOption,
            sortAscending: sortAscending,
            onSelect: onSelect,
            onRefresh: onRefresh,
            lastUpdatedText: lastUpdatedText
        )
    }
}

// MARK: - Representable Extension: Coordinator
extension SourceAppsTableRepresentableView { class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
    var sources: [ASRepository]
    var searchText: String
    var sortOption: SourceAppsView.SortOption
    var sortAscending: Bool
    let onSelect: (SourceAppsView.SourceAppRoute) -> Void
    var onRefresh: (() async -> Void)?
    var lastUpdatedText: String?
    var didAutoPull = false
    
    private var _groupedAppsByNameFirstLetter: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
    private var _groupedAppsByDate: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
    private var _sortedSectionTitles: [String] = []
    
    private var _cachedSortedApps: [(source: ASRepository, app: ASRepository.App)] = []
    weak var uiTableView: UITableView?
    private var _headerHost: UIHostingController<AnyView>?
    
    private var _allAppsWithSource: [(source: ASRepository, app: ASRepository.App)] {
        sources.flatMap { source in source.apps.map { (source: source, app: $0) } }
    }
    
    private var _sortedApps: [(source: ASRepository, app: ASRepository.App)] {
        if !_cachedSortedApps.isEmpty {
            return _cachedSortedApps
        }
        _cachedSortedApps = _calculateSortedApps()
        return _cachedSortedApps
    }
    
    init(
        sources: [ASRepository],
        searchText: String,
        sortOption: SourceAppsView.SortOption,
        sortAscending: Bool,
        onSelect: @escaping (SourceAppsView.SourceAppRoute) -> Void,
        onRefresh: (() async -> Void)? = nil,
        lastUpdatedText: String? = nil
    ) {
        self.sources = sources
        self.searchText = searchText
        self.sortOption = sortOption
        self.sortAscending = sortAscending
        self.onSelect = onSelect
        self.onRefresh = onRefresh
        self.lastUpdatedText = lastUpdatedText
        super.init()
        
        if sortOption != .default {
            invalidateCache()
        }
    }
    
    /// 「最后更新」+ 可选 News，作为 tableHeader，始终在 searchable 下方，避免旧系统 safeAreaInset 错位。
    func rebuildTableHeader(
        on tableView: UITableView,
        lastUpdatedText: String?,
        sources: [ASRepository]
    ) {
        let news: [ASRepository.News]? = {
            guard
                sources.count == 1,
                let items = sources.first?.news,
                !items.isEmpty
            else { return nil }
            return items
        }()
        
        guard lastUpdatedText != nil || news != nil else {
            tableView.tableHeaderView = nil
            _headerHost = nil
            return
        }
        
        let root = AnyView(
            VStack(alignment: .leading, spacing: 0) {
                if let lastUpdatedText {
                    HStack(spacing: 8) {
                        Text(lastUpdatedText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemBackground))
                }
                if let news {
                    SourceNewsView(news: news)
                        .frame(height: 161)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        )
        
        let host: UIHostingController<AnyView>
        if let existing = _headerHost {
            existing.rootView = root
            host = existing
        } else {
            host = UIHostingController(rootView: root)
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = true
            _headerHost = host
        }
        
        let width = max(tableView.bounds.width, UIScreen.main.bounds.width)
        let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        let height = host.sizeThatFits(in: target).height
        host.view.frame = CGRect(x: 0, y: 0, width: width, height: max(height, 1))
        tableView.tableHeaderView = host.view
        
        // 宽度尚未布局完成时再量一次，避免旧系统 header 高度为 0 / 错位
        DispatchQueue.main.async { [weak tableView, weak host] in
            guard let tableView, let host, tableView.tableHeaderView === host.view else { return }
            let w = max(tableView.bounds.width, 1)
            let size = host.sizeThatFits(in: CGSize(width: w, height: UIView.layoutFittingCompressedSize.height))
            let frame = CGRect(x: 0, y: 0, width: w, height: max(size.height, 1))
            if host.view.frame != frame {
                host.view.frame = frame
                tableView.tableHeaderView = host.view
            }
        }
    }
    
    @objc func handlePullToRefresh() {
        guard let onRefresh else {
            finishRefreshing(animated: true)
            return
        }
        Task {
            await onRefresh()
            await MainActor.run {
                self.finishRefreshing(animated: true)
            }
        }
    }
    
    func finishRefreshing(animated: Bool) {
        guard let tableView = uiTableView else { return }
        if tableView.refreshControl?.isRefreshing == true {
            tableView.refreshControl?.endRefreshing()
        }
        // 强制弹回，避免部分系统 refreshControl 结束后 contentOffset 悬空叠加搜索栏
        let top = -tableView.adjustedContentInset.top
        if tableView.contentOffset.y < top - 0.5 {
            tableView.setContentOffset(CGPoint(x: 0, y: top), animated: animated)
        }
        applyBottomSafeInsetIfNeeded()
    }
    
    func applyBottomSafeInsetIfNeeded() {
        guard let tableView = uiTableView else { return }
        // 悬浮 Tab 栏下，UITableView 的 safeAreaInsets.bottom 在部分系统为 0 → 内容穿透
        let systemBottom = tableView.safeAreaInsets.bottom
        let needed = systemBottom > 8 ? systemBottom + 8 : 72
        if abs(tableView.contentInset.bottom - needed) > 1 {
            var inset = tableView.contentInset
            inset.bottom = needed
            tableView.contentInset = inset
            tableView.verticalScrollIndicatorInsets.bottom = needed
        }
    }
    
    private func _calculateSortedApps() -> [(source: ASRepository, app: ASRepository.App)] {
        let filtered = _allAppsWithSource.filter {
            searchText.isEmpty ||
            ($0.app.name?.localizedCaseInsensitiveContains(searchText) ?? false) ||
            ($0.app.description?.localizedCaseInsensitiveContains(searchText) ?? false) ||
            ($0.app.subtitle?.localizedCaseInsensitiveContains(searchText) ?? false) ||
            ($0.app.localizedDescription?.localizedCaseInsensitiveContains(searchText) ?? false)
        }
        
        switch sortOption {
        case .default:
            _groupedAppsByDate = [:]
            _groupedAppsByNameFirstLetter = [:]
            _sortedSectionTitles = []
            return sortAscending ? filtered : filtered.reversed()
        case .date:
            // ascending=false（默认）：新→旧；true：旧→新
            let sorted = filtered.sorted {
                let d1 = $0.app.currentDate?.date ?? .distantPast
                let d2 = $1.app.currentDate?.date ?? .distantPast
                return sortAscending ? (d1 < d2) : (d1 > d2)
            }
            
            let formatter = DateFormatter()
            formatter.dateFormat = "MMMM d, yyyy"
            
            let grouped = Dictionary(grouping: sorted) {
                $0.app.currentDate?.date.stripTime() ?? .distantPast
            }
            
            let sortedDates = grouped.keys.sorted(by: { sortAscending ? $0 < $1 : $0 > $1 })
            
            _groupedAppsByDate = grouped.reduce(into: [:]) { result, pair in
                let key = formatter.string(from: pair.key)
                result[key] = pair.value
            }
            
            _sortedSectionTitles = sortedDates.map { formatter.string(from: $0) }
            return sorted
        case .name:
            let sorted = filtered.sorted {
                let n1 = $0.app.name ?? ""
                let n2 = $1.app.name ?? ""
                let comparison = n1.localizedCaseInsensitiveCompare(n2) == .orderedAscending
                return sortAscending ? comparison : !comparison
            }
            _groupedAppsByNameFirstLetter = Dictionary(grouping: sorted) {
                let first = $0.app.name?.trimmingCharacters(in: .whitespacesAndNewlines).first?.uppercased() ?? "#"
                return first.range(of: "[A-Z]", options: .regularExpression) != nil ? first : "#"
            }
            _sortedSectionTitles = _groupedAppsByNameFirstLetter.keys.sorted(by: {
                if $0 == "#" { return false }
                if $1 == "#" { return true }
                return sortAscending ? $0 < $1 : $0 > $1
            })
            return sorted
        }
    }
    
    func invalidateCache() {
        _cachedSortedApps = _calculateSortedApps()
        if let tableView = uiTableView {
            UIView.transition(with: tableView, duration: 0.3, options: [.transitionCrossDissolve], animations: {
                tableView.reloadData()
            })
        }
    }
    
    // MARK: TableView
    
    func numberOfSections(in tableView: UITableView) -> Int {
        switch sortOption {
        case .default: 1
        case .name, .date: _sortedSectionTitles.count
        }
    }
    
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch sortOption {
        case .default: _sortedApps.count
        case .name: _groupedAppsByNameFirstLetter[_sortedSectionTitles[section]]?.count ?? 0
        case .date: _groupedAppsByDate[_sortedSectionTitles[section]]?.count ?? 0
        }
    }
    
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "AppCell", for: indexPath)
        let entry: (source: ASRepository, app: ASRepository.App)
        switch sortOption {
        case .default: entry = _sortedApps[indexPath.row]
        case .name: entry = _groupedAppsByNameFirstLetter[_sortedSectionTitles[indexPath.section]]?[indexPath.row] ?? _sortedApps[indexPath.row]
        case .date: entry = _groupedAppsByDate[_sortedSectionTitles[indexPath.section]]?[indexPath.row] ?? _sortedApps[indexPath.row]
        }

        cell.contentConfiguration = UIHostingConfiguration {
            SourceAppsCellView(source: entry.source, app: entry.app)
        }
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        
        let entry: (source: ASRepository, app: ASRepository.App)
        switch sortOption {
        case .default: entry = _sortedApps[indexPath.row]
        case .name: entry = _groupedAppsByNameFirstLetter[_sortedSectionTitles[indexPath.section]]?[indexPath.row] ?? _sortedApps[indexPath.row]
        case .date: entry = _groupedAppsByDate[_sortedSectionTitles[indexPath.section]]?[indexPath.row] ?? _sortedApps[indexPath.row]
        }
        
        onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "SectionHeader")
        let title: String
        
        switch sortOption {
        case .default: title = .localized("%lld Apps", arguments: _sortedApps.count)
        case .name, .date: title = _sortedSectionTitles[section]
        }
        
        headerView?.contentConfiguration = UIHostingConfiguration {
            HStack {
                Text(verbatim: title)
                Spacer()
            }
            .font(.headline)
            .padding(.vertical, 2)
        }
        
        return headerView
    }
    
    func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        sortOption == .name ? _sortedSectionTitles : nil
    }
    
    func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        _sortedSectionTitles.firstIndex(of: title) ?? 0
    }
    
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        // 应用商店列表禁用长按菜单
        return nil
    }
}}
