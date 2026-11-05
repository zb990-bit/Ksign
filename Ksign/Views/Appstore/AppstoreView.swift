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
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
	
	var body: some View {
		NavigationStack {
			SourceAppsView(fromAppStore: true, object: Array(_sources), viewModel: _viewModel)
				// 源增删时强制重建，避免首次加源后仍拿着空的 object 不刷新
				.id(_sources.map(\.objectID))
		}
		// 进入/源数量变化：先展示缓存，再后台刷新（带 UDID，不打断列表）
		.task(id: _sources.map(\.objectID)) {
			let list = Array(_sources)
			guard !list.isEmpty else { return }
			// 等一拍，确保签包装入的 UDID 已同步到 UserDefaults（与加源 bootstrap 错开）
			try? await Task.sleep(nanoseconds: 150_000_000)
			await _viewModel.fetchSources(list, refresh: true)
		}
	}
}
