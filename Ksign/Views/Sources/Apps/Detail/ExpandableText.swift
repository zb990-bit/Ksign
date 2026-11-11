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
	/// Keep each paragraph on a single line (scale down instead of wrapping mid-sentence).
	var keepParagraphsOnOneLine: Bool = false

	@State private var expanded: Bool
	@State private var truncated: Bool = false

	init(
		text: String,
		lineLimit: Int,
		initiallyExpanded: Bool = false,
		keepParagraphsOnOneLine: Bool = false
	) {
		self.text = text
		self.lineLimit = lineLimit
		self.initiallyExpanded = initiallyExpanded
		self.keepParagraphsOnOneLine = keepParagraphsOnOneLine
		_expanded = State(initialValue: initiallyExpanded)
	}

	private var paragraphs: [String] {
		text
			.replacingOccurrences(of: "\r\n", with: "\n")
			.replacingOccurrences(of: "@@@", with: "\n")
			.components(separatedBy: .newlines)
			.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
			.filter { !$0.isEmpty }
	}

	private var visibleParagraphs: [String] {
		guard keepParagraphsOnOneLine else { return paragraphs }
		if expanded || paragraphs.count <= lineLimit {
			return paragraphs
		}
		return Array(paragraphs.prefix(lineLimit))
	}

	private var needsToggle: Bool {
		if keepParagraphsOnOneLine {
			return paragraphs.count > lineLimit
		}
		return truncated
	}

	var body: some View {
		VStack(alignment: .leading, spacing: 8) {
			if keepParagraphsOnOneLine {
				VStack(alignment: .leading, spacing: 6) {
					ForEach(Array(visibleParagraphs.enumerated()), id: \.offset) { _, line in
						Text(line)
							.font(.subheadline)
							.foregroundStyle(.primary)
							.lineLimit(1)
							.minimumScaleFactor(0.68)
							.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
			} else {
				Text(text)
					.font(.subheadline)
					.lineLimit(expanded ? nil : lineLimit)
					.fixedSize(horizontal: false, vertical: expanded)
					.background(measurementBackground)
			}

			if needsToggle {
				Button {
					withAnimation(.easeInOut(duration: 0.2)) {
						expanded.toggle()
					}
				} label: {
					HStack(spacing: 6) {
						Text(expanded ? .localized("Less") : .localized("More"))
							.font(.subheadline.weight(.semibold))
						Image(systemName: expanded ? "chevron.up" : "chevron.down")
							.font(.caption.weight(.bold))
					}
					.foregroundStyle(Color.accentColor)
					.frame(maxWidth: .infinity)
					.padding(.vertical, 8)
					.background(
						RoundedRectangle(cornerRadius: 10, style: .continuous)
							.fill(Color.accentColor.opacity(0.12))
					)
				}
				.buttonStyle(.plain)
			}
		}
	}

	private var measurementBackground: some View {
		Text(text)
			.font(.subheadline)
			.fixedSize(horizontal: false, vertical: true)
			.hidden()
			.background(
				GeometryReader { proxy in
					Color.clear
						.onAppear {
							let totalHeight = proxy.size.height
							let lineHeight = UIFont.preferredFont(forTextStyle: .subheadline).lineHeight
							truncated = totalHeight > lineHeight * CGFloat(lineLimit) + 1
						}
				}
			)
	}
}
