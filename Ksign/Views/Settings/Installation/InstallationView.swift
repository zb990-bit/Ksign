//
//  InstallationView.swift
//  Feather
//
//  Created by samara on 3.06.2025.
//

import SwiftUI

enum AppInstallationMethod {
    case server
    case iDevice

    // The iDevice implementation remains available in source, but the app
    // no longer reads its old setting for either single or bulk installation.
    static let current: Self = .server
}

// MARK: - View
struct InstallationView: View {
    var body: some View {
        ServerView()
    }
}

