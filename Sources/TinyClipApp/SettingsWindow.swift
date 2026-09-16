import SwiftUI

struct SettingsView: View {
    let store: TemporaryStore
    var showWelcome: () -> Void = {}
    @AppStorage(PreferenceKey.keepsFiles) private var keepsFiles = false
    @AppStorage(PreferenceKey.lifetime) private var lifetime = Lifetime.day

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
                LabeledContent("Ways to use TinyClip") {
                    Button("Show Welcome", action: showWelcome)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func showFolder() {
        try? store.create()
        NSWorkspace.shared.open(store.folder)
    }
}
