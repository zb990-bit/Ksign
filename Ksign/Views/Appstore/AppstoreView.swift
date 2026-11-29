//
//  AppstoreView.swift
//  Ksign
//
//  Created by Nagata Asami on 3/8/25.
//

import SwiftUI
import CoreData
import AltSourceKit

struct AppstoreView: View {
	@StateObject private var _viewModel = SourcesViewModel.shared
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .default
	) private var _sources: FetchedResults<AltSource>
	
	var body: some View {
		NavigationStack {
			SourceAppsView(fromAppStore: true, object: Array(_sources), viewModel: _viewModel)
				// 源增删时强制重建，避免首次加源后仍拿着空的 object 不刷新
				.id(_sources.map(\.objectID))
		}
		.task(id: _sources.map(\.objectID)) {
			await _bootstrapAndFetch()
		}
	}
	
	/// 首次安装：等默认源 bootstrap 完成再拉列表，避免一直转圈到杀进程才好。
	private func _bootstrapAndFetch() async {
		_ = await DefaultSourceBootstrap.ensureDefaultSource()
		
		// FetchRequest 偶发晚于 Core Data 写入；短暂重试 Storage
		var list = Array(_sources)
		if list.isEmpty {
			for _ in 0..<12 {
				list = Storage.shared.getSources()
				if !list.isEmpty { break }
				try? await Task.sleep(nanoseconds: 250_000_000)
			}
		}
		guard !list.isEmpty else { return }
		
		// 等一拍，确保签包装入的 UDID 已同步到 UserDefaults
		try? await Task.sleep(nanoseconds: 150_000_000)
		await _viewModel.fetchSources(list, refresh: true)
	}
}
