//
//  UDIDSafariView.swift
//  Ksign
//
//  In-app profile download page (SFSafariViewController), similar to 轻松签.
//

import SwiftUI
import SafariServices

struct UDIDSafariView: UIViewControllerRepresentable {
	let url: URL
	var onDismiss: (() -> Void)?

	func makeCoordinator() -> Coordinator {
		Coordinator(onDismiss: onDismiss)
	}

	func makeUIViewController(context: Context) -> SFSafariViewController {
		let config = SFSafariViewController.Configuration()
		config.barCollapsingEnabled = true
		let controller = SFSafariViewController(url: url, configuration: config)
		controller.delegate = context.coordinator
		controller.dismissButtonStyle = .done
		return controller
	}

	func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {
		context.coordinator.onDismiss = onDismiss
	}

	final class Coordinator: NSObject, SFSafariViewControllerDelegate {
		var onDismiss: (() -> Void)?

		init(onDismiss: (() -> Void)?) {
			self.onDismiss = onDismiss
		}

		func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
			onDismiss?()
		}
	}
}
