import SwiftUI

struct SettingsView: View {
    let store: TemporaryStore
    var pulse: AppPulse = .shared
    var showWelcome: () -> Void = {}
    var showFeedback: (() -> Void)? = nil
    var checkForUpdates: (() -> Void)? = nil
    @AppStorage(PreferenceKey.keepsFiles) private var keepsFiles = false
    @AppStorage(PreferenceKey.lifetime) private var lifetime = Lifetime.day
    @State private var isShowingFeedback = false

    var body: some View {
        Form {
            Section {
                Toggle("Keep the smaller file next to the original", isOn: $keepsFiles)
            } footer: {
                Text("Otherwise TinyClip makes a temporary copy, just for pasting.")
            }
            Section {
                Picker("Delete temporary copies after", selection: $lifetime) {
                    ForEach(Lifetime.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                LabeledContent("Temporary copies") {
                    Button("Show in Finder", action: showFolder)
                }
            }
            Section {
                AppPulseTelemetryToggle(pulse: pulse)
                LabeledContent("Feedback") {
                    Button("Send Feedback…", action: openFeedback)
                }
            }
            Section {
                if let checkForUpdates {
                    LabeledContent("Updates") {
                        Button("Check for Updates…", action: checkForUpdates)
                    }
                }
                LabeledContent("Ways to use TinyClip") {
                    Button("Show Welcome", action: showWelcome)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(isPresented: $isShowingFeedback) {
            AppPulseFeedbackSheet(pulse: pulse) {
                isShowingFeedback = false
            }
        }
    }

    private func openFeedback() {
        if let showFeedback {
            showFeedback()
        } else {
            isShowingFeedback = true
        }
    }

    private func showFolder() {
        try? store.create()
        NSWorkspace.shared.open(store.folder)
    }
}
