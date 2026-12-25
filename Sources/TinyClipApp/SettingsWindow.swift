import SwiftUI
import TinyClipCore

struct SettingsView: View {
    let store: TemporaryStore
    var showWelcome: () -> Void = {}
    @AppStorage(PreferenceKey.keepsFiles) private var keepsFiles = false
    @AppStorage(PreferenceKey.lifetime) private var lifetime = Lifetime.day
    @AppStorage(PreferenceKey.quickVideoChoice) private var quickVideoChoice = PreferenceKey.quickLast
    @AppStorage(PreferenceKey.quickImageChoice) private var quickImageChoice = PreferenceKey.quickLast

    var body: some View {
        Form {
            Section {
                Toggle("Save compressed files next to the original", isOn: $keepsFiles)
            } footer: {
                Text("Otherwise TinyClip makes a temporary copy, just for pasting.")
            }
            Section("Quick Compress") {
                Picker("Videos", selection: $quickVideoChoice) {
                    Text("Last used").tag(PreferenceKey.quickLast)
                    Divider()
                    ForEach(Destination.presetIDs, id: \.self) { id in
                        if let destination = Destination.presets[id] {
                            Text("\(destination.name) (under \(sizeText(destination.limitBytes)))").tag(id)
                        }
                    }
                    Text("Custom size").tag(JobModel.custom)
                }
                Picker("Photos", selection: $quickImageChoice) {
                    Text("Last used").tag(PreferenceKey.quickLast)
                    Divider()
                    ForEach(Destination.imagePresetIDs, id: \.self) { id in
                        if let destination = Destination.imagePresets[id] {
                            Text("\(destination.name) (under \(sizeText(destination.limitBytes)))").tag(id)
                        }
                    }
                    Text("Custom size").tag(JobModel.custom)
                }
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
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func showFolder() {
        try? store.create()
        NSWorkspace.shared.open(store.folder)
    }
}
