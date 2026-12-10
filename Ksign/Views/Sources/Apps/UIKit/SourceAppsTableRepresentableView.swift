//
//  SourceAppsTableView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import Combine
import AltSourceKit

// MARK: - Representable
struct SourceAppsTableRepresentableView: UIViewRepresentable {
    var sources: [ASRepository]
    @Binding var searchText: String
    @Binding var sortOption: SourceAppsView.SortOption
    @Binding var sortAscending: Bool
    var categoryFilter: String? = nil
    var paymentFilter: SourceAppsPaymentFilter = .all
    var onSelect: (SourceAppsView.SourceAppRoute) -> Void
    var onRefresh: (() async -> Void)? = nil
    var isRefreshing: Bool = false
    /// 进入页时自动弹出下拉刷新（仅触发一次由上层控制）
    var triggerAutoPull: Bool = false
    /// 单源页显示软件源公告板（应用商店总览不显示）
    var showBulletin: Bool = false
    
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
        // 收紧搜索栏与首个分区标题（日期）之间的空白
        if #available(iOS 15.0, *) {
            tableView.sectionHeaderTopPadding = 0
        }
        
        let refresh = UIRefreshControl()
        refresh.addTarget(context.coordinator, action: #selector(Coordinator.handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refresh
        context.coordinator.onRefresh = onRefresh
        
        // 新旧系统均可点进详情（旧系统此前 allowsSelection=false 导致点击无反应）
        tableView.allowsSelection = true
        
        context.coordinator.showBulletin = showBulletin
        context.coordinator.rebuildTableHeader(on: tableView, sources: sources)
        
        return tableView
    }
    
    func updateUIView(_ tableView: UITableView, context: Context) {
        context.coordinator.uiTableView = tableView
        context.coordinator.onRefresh = onRefresh
        
        let sourcesChanged = context.coordinator.sources != sources
        let searchChanged = context.coordinator.searchText != searchText
        let sortOptionChanged = context.coordinator.sortOption != sortOption
        let sortDirectionChanged = context.coordinator.sortAscending != sortAscending
        let categoryChanged = context.coordinator.categoryFilter != categoryFilter
        let paymentChanged = context.coordinator.paymentFilter != paymentFilter
        let bulletinChanged = context.coordinator.showBulletin != showBulletin
        
        context.coordinator.sources = sources
        context.coordinator.searchText = searchText
        context.coordinator.sortOption = sortOption
        context.coordinator.sortAscending = sortAscending
        context.coordinator.categoryFilter = categoryFilter
        context.coordinator.paymentFilter = paymentFilter
        context.coordinator.showBulletin = showBulletin
        
        if sourcesChanged || searchChanged || sortOptionChanged || sortDirectionChanged
            || categoryChanged || paymentChanged {
            context.coordinator.invalidateCache()
        }
        
        if sourcesChanged || bulletinChanged || tableView.tableHeaderView == nil {
            context.coordinator.rebuildTableHeader(on: tableView, sources: sources)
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
            categoryFilter: categoryFilter,
            paymentFilter: paymentFilter,
            onSelect: onSelect,
            onRefresh: onRefresh,
            showBulletin: showBulletin
        )
    }
}

// MARK: - Representable Extension: Coordinator
extension SourceAppsTableRepresentableView { class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
    var sources: [ASRepository]
    var searchText: String
    var sortOption: SourceAppsView.SortOption
    var sortAscending: Bool
    var categoryFilter: String?
    var paymentFilter: SourceAppsPaymentFilter
    let onSelect: (SourceAppsView.SourceAppRoute) -> Void
    var onRefresh: (() async -> Void)?
    var showBulletin: Bool
    var didAutoPull = false
    
    private var _groupedAppsByNameFirstLetter: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
    private var _groupedAppsByDate: [String: [(source: ASRepository, app: ASRepository.App)]] = [:]
    private var _sortedSectionTitles: [String] = []
    
    private var _cachedSortedApps: [(source: ASRepository, app: ASRepository.App)] = []
    weak var uiTableView: UITableView?
    private var _headerHost: UIHostingController<AnyView>?
    /// UIHostingConfiguration 在部分系统上不跟 ObservableObject；下载变化时刷可见行
    private var _downloadCancellable: AnyCancellable?
    private struct DownloadCellState: Equatable {
        let task: ObjectIdentifier
        let isPaused: Bool
        let isHandlingPackage: Bool
    }
    private var _lastDownloadStates: [String: DownloadCellState] = [:]
    private var _lastCompletedIds: Set<String> = []
    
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
        categoryFilter: String?,
        paymentFilter: SourceAppsPaymentFilter,
        onSelect: @escaping (SourceAppsView.SourceAppRoute) -> Void,
        onRefresh: (() async -> Void)? = nil,
        showBulletin: Bool = false
    ) {
        self.sources = sources
        self.searchText = searchText
        self.sortOption = sortOption
        self.sortAscending = sortAscending
        self.categoryFilter = categoryFilter
        self.paymentFilter = paymentFilter
        self.onSelect = onSelect
        self.onRefresh = onRefresh
        self.showBulletin = showBulletin
        super.init()
        
        if sortOption != .default {
            invalidateCache()
        }
        _bindDownloadUpdates()
    }
    
    private func _bindDownloadUpdates() {
        _downloadCancellable = DownloadManager.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .throttle(for: .milliseconds(120), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                self?._reloadVisibleDownloadCellsIfNeeded()
            }
    }
    
    private func _reloadVisibleDownloadCellsIfNeeded() {
        guard let tableView = uiTableView else { return }
        let manager = DownloadManager.shared
        var states: [String: DownloadCellState] = [:]
        for download in manager.downloads {
            states[download.id] = DownloadCellState(
                task: ObjectIdentifier(download), isPaused: download.isPaused, isHandlingPackage: download.isHandlingPackage
            )
        }
        let completed = manager.completedIds
        var changedIds = completed.symmetricDifference(_lastCompletedIds)
        for id in Set(states.keys).union(_lastDownloadStates.keys) where states[id] != _lastDownloadStates[id] {
            changedIds.insert(id)
        }
        _lastDownloadStates = states
        _lastCompletedIds = completed
        guard !changedIds.isEmpty else { return }
        // 别的任务变化不重配当前行，否则 UIKit 可能会丢弃正在进行的按钮点击。
        let paths = (tableView.indexPathsForVisibleRows ?? []).filter { indexPath in
            guard let entry = _entry(at: indexPath) else { return false }
            return changedIds.contains(entry.app.currentUniqueId)
        }
        guard !paths.isEmpty else { return }
        UIView.performWithoutAnimation {
            tableView.reconfigureRows(at: paths)
        }
    }
    
    /// 单源：公告板 + 可选 News（「最后更新」已移到导航栏标题旁）
    func rebuildTableHeader(
        on tableView: UITableView,
        sources: [ASRepository]
    ) {
        let bulletinText: String? = {
            guard
                showBulletin,
                sources.count == 1,
                let text = sources.first?.message,
                !text.isEmpty
            else { return nil }
            return text
        }()
        
        let news: [ASRepository.News]? = {
            guard
                sources.count == 1,
                let items = sources.first?.news,
                !items.isEmpty
            else { return nil }
            return items
        }()
        
        guard bulletinText != nil || news != nil else {
            tableView.tableHeaderView = nil
            _headerHost = nil
            return
        }
        
        let root = AnyView(
            VStack(spacing: 0) {
                if let bulletinText {
                    SourceBulletinView(text: bulletinText)
                }
                if let news {
                    SourceNewsView(news: news)
                        .frame(height: 161)
                        .frame(maxWidth: .infinity, alignment: .leading)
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
    
    private func _matchesFilters(_ entry: (source: ASRepository, app: ASRepository.App)) -> Bool {
        if !searchText.isEmpty {
            let hit =
                (entry.app.name?.localizedCaseInsensitiveContains(searchText) ?? false)
                || (entry.app.description?.localizedCaseInsensitiveContains(searchText) ?? false)
                || (entry.app.subtitle?.localizedCaseInsensitiveContains(searchText) ?? false)
                || (entry.app.localizedDescription?.localizedCaseInsensitiveContains(searchText) ?? false)
            if !hit { return false }
        }
        
        if let categoryFilter, !categoryFilter.isEmpty {
            let appCategory = (entry.app.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if appCategory != categoryFilter { return false }
        }
        
        // 付费筛选对齐后台 lock：0=免费，1=收费（与是否已解锁无关）
        switch paymentFilter {
        case .all:
            break
        case .free:
            if !entry.app.isFreeInSource { return false }
        case .paid:
            if !entry.app.isPaidInSource { return false }
        }
        
        return true
    }
    
    private func _calculateSortedApps() -> [(source: ASRepository, app: ASRepository.App)] {
        let filtered = _allAppsWithSource.filter { _matchesFilters($0) }
        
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
            
            // 本地化日期（中文为「2026年11月3日」），避免旧系统英文模板「十一月 3, 2026」不协调
            let formatter = DateFormatter()
            formatter.locale = .current
            formatter.setLocalizedDateFormatFromTemplate("yMMMMd")
            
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
        // Plain reload — crossDissolve made every icon flash on sort/filter/source updates.
        uiTableView?.reloadData()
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
    
    private func _entry(at indexPath: IndexPath) -> (source: ASRepository, app: ASRepository.App)? {
        let entries: [(source: ASRepository, app: ASRepository.App)]
        switch sortOption {
        case .default:
            guard indexPath.section == 0 else { return nil }
            entries = _sortedApps
        case .name, .date:
            guard _sortedSectionTitles.indices.contains(indexPath.section) else { return nil }
            let title = _sortedSectionTitles[indexPath.section]
            entries = (sortOption == .name ? _groupedAppsByNameFirstLetter[title] : _groupedAppsByDate[title]) ?? []
        }
        guard entries.indices.contains(indexPath.row) else { return nil }
        return entries[indexPath.row]
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "AppCell", for: indexPath)
        guard let entry = _entry(at: indexPath) else {
            cell.contentConfiguration = nil
            return cell
        }
        cell.contentConfiguration = UIHostingConfiguration {
            SourceAppsCellView(source: entry.source, app: entry.app)
        }
        return cell
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let entry = _entry(at: indexPath) else { return }
        onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "SectionHeader")
        let title: String
        
        switch sortOption {
        case .default: title = .localized("%lld Apps", arguments: _sortedApps.count)
        case .name, .date: title = _sortedSectionTitles[section]
        }
        
        // 旧系统 UIHostingConfiguration 分区头易显得突兀/错位，改用系统 List 样式
        var config = UIListContentConfiguration.plainHeader()
        config.text = title
        config.textProperties.font = .systemFont(ofSize: 13, weight: .semibold)
        config.textProperties.color = .secondaryLabel
        config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16)
        headerView?.contentConfiguration = config
        
        if #available(iOS 15.0, *) {
            var bg = UIBackgroundConfiguration.listPlainHeaderFooter()
            bg.backgroundColor = .systemBackground
            headerView?.backgroundConfiguration = bg
        } else {
            headerView?.backgroundView = {
                let v = UIView()
                v.backgroundColor = .systemBackground
                return v
            }()
        }
        
        return headerView
    }
    
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        UITableView.automaticDimension
    }
    
    func tableView(_ tableView: UITableView, estimatedHeightForHeaderInSection section: Int) -> CGFloat {
        22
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
