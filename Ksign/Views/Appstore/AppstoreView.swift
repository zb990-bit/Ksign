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
		}
		// 进入/切回应用商店：先展示缓存，再后台刷新（不打断列表）
		.onAppear {
			Task {
				await _viewModel.fetchSources(_sources, refresh: true)
			}
		}
	}
}
