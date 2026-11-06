//
//  ExpandableText.swift
//  Feather
//
//  Created by samsam on 7/26/25.
//


import SwiftUI

struct ExpandableText: View {
	let text: String
	let lineLimit: Int
	var initiallyExpanded: Bool = false

	@State private var expanded: Bool
	@State private var truncated: Bool = false

	init(text: String, lineLimit: Int, initiallyExpanded: Bool = false) {
		self.text = text
		self.lineLimit = lineLimit
		self.initiallyExpanded = initiallyExpanded
		_expanded = State(initialValue: initiallyExpanded)
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 4) {
			Text(text)
				.lineLimit(expanded ? nil : lineLimit)
				.background(
					Text(text)
						.fixedSize(horizontal: false, vertical: true)
						.hidden()
						.background(GeometryReader { proxy in
							Color.clear
								.onAppear {
									let totalHeight = proxy.size.height
									let lineHeight = UIFont.preferredFont(forTextStyle: .body).lineHeight
									truncated = totalHeight > lineHeight * CGFloat(lineLimit) + 1
								}
						})
				)
				.onTapGesture {
					withAnimation {
						expanded.toggle()
					}
				}

			if truncated {
				Button(action: {
					withAnimation {
						expanded.toggle()
					}
				}) {
					Text(expanded ? .localized("Less") : .localized("More"))
						.font(.caption)
						.foregroundColor(.accentColor)
				}
			}
		}
	}
}
