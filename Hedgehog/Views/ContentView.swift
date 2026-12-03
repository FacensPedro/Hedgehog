import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var jitManager: JITManager
    @EnvironmentObject private var pairingManager: PairingManager

    @State private var searchText = ""
    @State private var isShowingPairingImporter = false
    @State private var isShowingScriptImporter = false
    @State private var isShowingConnectionSettings = false
    @State private var importError: String?

    private let supportedApps = SupportedApp.defaultList
    private let surfaceColor = Color(red: 0.13, green: 0.13, blue: 0.15)

    private var filteredApps: [SupportedApp] {
        guard !searchText.isEmpty else { return supportedApps }
        return supportedApps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 14) {
                    pairingPanel
                    statusHeader

                    List {
                        Section {
                            ForEach(filteredApps) { app in
                                Button {
                                    jitManager.enableJIT(for: app)
                                } label: {
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(app.name)
                                                .font(.headline)
                                                .foregroundStyle(.white)
                                            Text(app.bundleIdentifier)
                                                .font(.caption)
                                                .foregroundStyle(.gray)
                                        }
                                        Spacer(minLength: 8)
                                        Text(app.category)
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.85))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Color.black.opacity(0.55))
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                    }
                                    .padding(.vertical, 7)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(surfaceColor)
                                .listRowSeparator(.hidden)
                                .disabled(jitManager.isProcessing || !pairingManager.hasPairingFile)
                            }
                        } header: {
                            Text("Supported Apps")
                                .foregroundStyle(.gray)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color.black)
                }
                .padding(.top, 8)
            }
            .navigationTitle("Hedgehog")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search apps")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        isShowingScriptImporter = true
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .accessibilityLabel("Import JavaScript script")

                    Button {
                        isShowingPairingImporter = true
                    } label: {
                        Image(systemName: "doc.badge.plus")
                    }
                    .accessibilityLabel("Import pairing file")

                    Button {
                        isShowingConnectionSettings = true
                    } label: {
                        Image(systemName: "network")
                    }
                    .accessibilityLabel("Connection settings")

                    Button {
                        if pairingManager.isPairing {
                            pairingManager.cancelPairing()
                        } else {
                            pairingManager.startOnDevicePairing()
                        }
                    } label: {
                        Image(systemName: pairingManager.isPairing ? "xmark.circle" : "iphone.gen3.radiowaves.left.and.right")
                    }
                    .accessibilityLabel(pairingManager.isPairing ? "Cancel pairing" : "Pair this device")
                }
            }
            .sheet(isPresented: $isShowingConnectionSettings) {
                ConnectionSettingsView()
            }
            .fileImporter(
                isPresented: $isShowingScriptImporter,
                allowedContentTypes: [UTType(filenameExtension: "js") ?? .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        _ = try ScriptStore.importScript(from: url)
                        importError = nil
                    } catch {
                        importError = error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .fileImporter(
                isPresented: $isShowingPairingImporter,
                allowedContentTypes: PairingFileStore.supportedContentTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        try pairingManager.importPairingFile(from: url)
                        importError = nil
                    } catch {
                        importError = error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .confirmationDialog(
                externalRequestTitle,
                isPresented: Binding(
                    get: { jitManager.pendingExternalRequest != nil },
                    set: { isPresented in
                        if !isPresented { jitManager.rejectExternalRequest() }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button(externalRequestActionTitle) {
                    jitManager.approveExternalRequest()
                }
                Button("Cancel", role: .cancel) {
                    jitManager.rejectExternalRequest()
                }
            } message: {
                Text(externalRequestDescription)
            }
            .alert(
                "Import Error",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { if !$0 { importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    private var pairingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: pairingManager.hasPairingFile ? "lock.shield.fill" : "lock.slash")
                    .foregroundStyle(pairingManager.hasPairingFile ? .green : .orange)
                Text(pairingManager.hasPairingFile ? "Device paired" : "Device not paired")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if pairingManager.isPairing {
                    ProgressView().tint(.white)
                }
            }

            Text(pairingManager.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)

            if let deviceName = pairingManager.pairedDeviceName {
                Text([deviceName, pairingManager.pairedDeviceModel ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let exportURL = pairingManager.exportURL {
                ShareLink(item: exportURL) {
                    Label("Share pairing file", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.bordered)
            }

            if let pin = pairingManager.pinCode {
                Text(pin)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }

            HStack(spacing: 10) {
                Button("Pair on this device") {
                    pairingManager.startOnDevicePairing()
                }
                .buttonStyle(.borderedProminent)
                .disabled(pairingManager.isPairing)

                Button("Import file") {
                    isShowingPairingImporter = true
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    private var statusHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(jitManager.isProcessing ? Color.orange : Color.gray)
                .frame(width: 9, height: 9)
            Text(jitManager.statusMessage)
                .font(.subheadline)
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 4)
            if jitManager.isProcessing {
                ProgressView().tint(.white)
            }
        }
        .padding(12)
        .background(surfaceColor)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }

    private var externalRequestTitle: String {
        guard let request = jitManager.pendingExternalRequest else { return "External Request" }
        switch request.action {
        case .enableJIT: return "Enable JIT?"
        case .launchApp: return "Launch App?"
        case .killProcess: return "Kill Process?"
        }
    }

    private var externalRequestActionTitle: String {
        guard let request = jitManager.pendingExternalRequest else { return "Continue" }
        switch request.action {
        case .enableJIT:
            return request.scriptDataBase64 == nil ? "Enable JIT" : "Enable and Run Script"
        case .launchApp:
            return "Launch App"
        case .killProcess:
            return "Kill Process"
        }
    }

    private var externalRequestDescription: String {
        guard let request = jitManager.pendingExternalRequest else { return "An app requested an action." }
        switch request.action {
        case .enableJIT:
            let target = request.bundleIdentifier ?? request.processID.map { "PID \($0)" } ?? "the requested app"
            let script = request.scriptDataBase64 == nil ? "" : " and run a JIT script"
            return "An app using the StikDebug interface requested JIT for \(target)\(script)."
        case .launchApp:
            return "An app using the StikDebug interface requested to launch \(request.bundleIdentifier ?? "an application")."
        case .killProcess(let target):
            switch target {
            case .pid(let pid):
                return "An app using the StikDebug interface requested to terminate process PID \(pid)."
            case .name(let name):
                return "An app using the StikDebug interface requested to terminate process \(name)."
            }
        }
    }
}
