import SwiftUI
import UniformTypeIdentifiers

struct ScriptLibraryView: View {
    @State private var scripts = ScriptStore.scriptNames()
    @State private var isShowingImporter = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ScriptStore.bundledScriptNames, id: \.self) { name in
                        HStack(spacing: 12) {
                            Image(systemName: "shippingbox")
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name).font(.body.weight(.medium))
                                Text(name == "universal.js" || name == "legacy.js" ? "StikJIT built-in" : "Hedgehog built-in")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        .padding(.vertical, 3)
                    }
                } header: {
                    Text("Built-in scripts")
                } footer: {
                    Text("Universal and Legacy are provided by StikJIT. Geode and maciOS are bundled with Hedgehog. These scripts are available to compatible StikDebug requests by filename.")
                }

                Section {
                    if scripts.isEmpty {
                        ContentUnavailableView(
                            "No Scripts Installed",
                            systemImage: "curlybraces",
                            description: Text("Import a JavaScript file to add it to your script library.")
                        )
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(scripts, id: \.self) { name in
                            HStack(spacing: 12) {
                                Image(systemName: "doc.text")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, height: 36)
                                    .background(Color(uiColor: .tertiarySystemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 9))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(name)
                                        .font(.body.weight(.medium))
                                    Text("Documents / Scripts")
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
                            .padding(.vertical, 4)
                        }
                    }
                } header: {
                    Text("Library")
                } footer: {
                    Text("JavaScript files are validated as UTF-8 and limited to 1 MB. StikDebug-compatible requests can reference an installed script by filename.")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Scripts")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isShowingImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Import script")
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
