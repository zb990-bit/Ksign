//
//  SourcesView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import CoreData
import AltSourceKit
import SwiftUI
import NimbleViews

// MARK: - View
struct SourcesView: View {
	@StateObject var viewModel = SourcesViewModel.shared
	@StateObject private var _recommended = RecommendedSourcesService.shared
	@State private var _isAddingPresenting = false
	@State private var _addingSourceLoading = false
	@State private var _addingRecommendedURL: String?
	@State private var _searchText = ""
	
	private var _filteredSources: [AltSource] {
		_sources.filter { _searchText.isEmpty || ($0.name?.localizedCaseInsensitiveContains(_searchText) ?? false) }
	}

	/// 推荐源不参与搜索；已添加的从推荐区隐藏
	private var _visibleRecommended: [RecommendedSourceItem] {
		_recommended.items.filter { !RecommendedSourcesService.isAlreadyAdded($0, among: Array(_sources)) }
	}
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .default
	) private var _sources: FetchedResults<AltSource>
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Sources")) {
			NBListAdaptable {
				Section {
					NavigationLink {
						SourceAppsView(object: Array(_sources), viewModel: viewModel)
					} label: {
						HStack(spacing: 9) {
							Image(uiImage: AppIconImage.current()).appIconStyle()
							NBTitleWithSubtitleView(
								title: .localized("All Repositories"),
								subtitle: .localized("See all apps from your sources")
							)
						}
					}
					.buttonStyle(.plain)
				}
				
				NBSection(
					.localized("Repositories"),
					secondary: _filteredSources.count.description
				) {
					ForEach(_filteredSources) { source in
						NavigationLink {
							SourceAppsView(object: [source], viewModel: viewModel)
						} label: {
							SourcesCellView(source: source)
						}
						.buttonStyle(.plain)
					}
				}

				if !_visibleRecommended.isEmpty {
					NBSection("推荐源") {
						ForEach(_visibleRecommended) { item in
							_recommendedRow(item)
						}
					}
				}
			}
			.searchable(text: $_searchText, placement: .platform())
            .overlay {
                if _filteredSources.isEmpty && _visibleRecommended.isEmpty {
                    if #available(iOS 17, *) {
                        ContentUnavailableView {
                            Label(.localized("No Repositories"), systemImage: "globe.desk.fill")
                        } description: {
                            Text(.localized("Get started by adding your first repository."))
                        } actions: {
                            Button {
                                _isAddingPresenting = true
                            } label: {
                                Text(.localized("Add Source")).bg()
                            }
                        }
                    } else {
						VStack(spacing: 12) {
							Image(systemName: "globe.desk.fill")
								.font(.system(size: 40))
								.foregroundStyle(.secondary)
							Text(.localized("No Repositories"))
								.font(.headline)
							Text(.localized("Get started by adding your first repository."))
								.font(.subheadline)
								.foregroundStyle(.secondary)
								.multilineTextAlignment(.center)
							Button {
								_isAddingPresenting = true
							} label: {
								Text(.localized("Add Source")).bg()
							}
						}
						.padding()
					}
                }
            }
            .toolbar {
				NBToolbarButton(
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing,
					isDisabled: _addingSourceLoading
				) {
					_isAddingPresenting = true
				}
			}
			.sheet(isPresented: $_isAddingPresenting) {
				SourcesAddView()
					.presentationDetents([.medium])
			}
			.refreshable {
				await viewModel.fetchSources(_sources, refresh: true)
				await DefaultSourceBootstrap.reconcile()
			}
			.task {
				await DefaultSourceBootstrap.reconcile()
			}
		}
		.task(id: _sources.map(\.objectID)) {
			await viewModel.fetchSources(Array(_sources))
		}
	}

	@ViewBuilder
	private func _recommendedRow(_ item: RecommendedSourceItem) -> some View {
		let busy = _addingRecommendedURL == item.url
		FRIconCellView(
			title: item.name,
			subtitle: item.url,
			iconUrl: item.iconURL,
			trailing: AnyView(
				Button {
					_addRecommended(item)
				} label: {
					if busy {
						ProgressView()
							.controlSize(.small)
					} else {
						Text("添加")
							.font(.subheadline.weight(.semibold))
					}
				}
				.buttonStyle(.borderless)
				.disabled(busy || _addingSourceLoading)
			)
		)
	}

	private func _addRecommended(_ item: RecommendedSourceItem) {
		guard _addingRecommendedURL == nil else { return }
		guard let url = URL(string: item.url) else {
			UIAlertController.showAlertWithOk(
				title: .localized("Error"),
				message: "无效的源地址"
			)
			return
		}

		_addingRecommendedURL = item.url
		_addingSourceLoading = true

		Task { @MainActor in
			defer {
				_addingRecommendedURL = nil
				_addingSourceLoading = false
			}

			if RecommendedSourcesService.isAlreadyAdded(item, among: Storage.shared.getSources()) {
				return
			}

			do {
				let udid = BoundDeviceUDID.current
				// 推荐源常在 GitHub；限时拉取，避免按钮一直转圈
				let (data, payload) = try await Self._fetchRepository(from: url, udid: udid, timeoutSeconds: 20)
				let id = data.id ?? url.absoluteString
				if Storage.shared.sourceExists(id) {
					return
				}
				await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
					Storage.shared.addSource(url, repository: data, id: id) { _ in
						ServerSourceLedger.rememberRecommendedAdd(item.url)
						SourcesViewModel.shared.applyPreloaded(data, for: url, payload: payload)
						cont.resume()
					}
				}
			} catch {
				UIAlertController.showAlertWithOk(
					title: .localized("Error"),
					message: error.localizedDescription
				)
			}
		}
	}

	private static func _fetchRepository(
		from url: URL,
		udid: String?,
		timeoutSeconds: UInt64
	) async throws -> (ASRepository, Data) {
		try await withThrowingTaskGroup(of: (ASRepository, Data).self) { group in
			group.addTask {
				try await ASRepositoryFetcher.fetchPayload(from: url, udid: udid)
			}
			group.addTask {
				try await Task.sleep(nanoseconds: timeoutSeconds * 1_000_000_000)
				throw URLError(.timedOut)
			}
			let first = try await group.next()!
			group.cancelAll()
			return first
		}
	}
}
