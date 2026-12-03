import SwiftUI
import UniformTypeIdentifiers

struct ScriptLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scripts = ScriptStore.scriptNames()
    @State private var isShowingImporter = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if scripts.isEmpty {
                        Text("No custom scripts installed.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(scripts, id: \.self) { name in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(name)
                                    Text("Documents/Scripts")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    remove(name)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Delete \(name)")
                            }
                        }
                    }
                } header: {
                    Text("Installed JavaScript")
                } footer: {
                    Text("Custom scripts are validated as UTF-8 JavaScript files and limited to 1 MB. StikDebug links can request an installed script by its filename.")
                }
            }
            .navigationTitle("Scripts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        isShowingImporter = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                }
            }
            .fileImporter(
                isPresented: $isShowingImporter,
                allowedContentTypes: [UTType(filenameExtension: "js") ?? .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        _ = try ScriptStore.importScript(from: url)
                        refresh()
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .alert(
                "Script Error",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear(perform: refresh)
        }
    }

    private func remove(_ name: String) {
        do {
            try ScriptStore.removeScript(named: name)
            refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refresh() {
        scripts = ScriptStore.scriptNames()
    }
}
