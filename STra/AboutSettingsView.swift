//
//  AboutSettingsView.swift
//  STra
//
//  About tab for the settings window.
//

import SwiftUI

// MARK: - Shared version helper

private func appVersionString() -> String {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    return "v\(version)"
}

struct AboutSettingsView: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 4)

            Text("STra")
                .font(.system(size: 20, weight: .bold, design: .rounded))

            Text(appVersionString())
                .font(.system(size: 12, weight: .regular, design: .monospaced))
                .foregroundStyle(.secondary)

            if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                Text(copyright)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(L("Move your cursor over a word and press the shortcut to translate"))
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 20)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
