import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Tab: Hashable {
        case jit
        case scripts
        case tools
        case settings
    }

    @EnvironmentObject private var jitManager: JITManager
    @EnvironmentObject private var pairingManager: PairingManager

    @State private var selectedTab: Tab = .jit
    @State private var searchText = ""
    @State private var isShowingPairingImporter = false
    @State private var importError: String?

    private let surfaceColor = Color(uiColor: .secondarySystemBackground)

    private var filteredApps: [SupportedApp] {
        let apps = jitManager.installedApps
        guard !searchText.isEmpty else { return apps }
        return apps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            jitTab
                .tabItem {
                    Label("JIT", systemImage: "bolt.fill")
                }
                .tag(Tab.jit)

            ScriptLibraryView()
                .tabItem {
                    Label("Scripts", systemImage: "curlybraces")
                }
                .tag(Tab.scripts)

            DeviceToolsView()
                .tabItem {
                    Label("Tools", systemImage: "wrench.and.screwdriver")
                }
                .tag(Tab.tools)

            ConnectionSettingsView()
                .tabItem {
                    Label("Settings", systemImage: "gearshape")
                }
                .tag(Tab.settings)
        }
        .tint(.accentColor)
        .preferredColorScheme(.dark)
        .onChange(of: jitManager.statusMessage) { _, message in
            let level: DiagnosticLevel = message.localizedCaseInsensitiveContains("failed") ? .error : .info
            DiagnosticsCenter.shared.record(message, level: level, category: "JIT")
        }
        .onChange(of: pairingManager.statusMessage) { _, message in
            let level: DiagnosticLevel = message.localizedCaseInsensitiveContains("failed") ? .error : .info
            DiagnosticsCenter.shared.record(message, level: level, category: "Pairing")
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

    private var jitTab: some View {
        NavigationStack {
            List {
                Section {
                    pairingPanel
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)

                    statusPanel
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                Section {
                    if jitManager.isLoadingApps {
                        HStack {
                            ProgressView()
                            Text("Discovering installed apps…")
                                .foregroundStyle(.secondary)
                        }
                    } else if filteredApps.isEmpty {
                        ContentUnavailableView(
                            pairingManager.hasPairingFile ? "No JIT-enabled apps found" : "Pair your device first",
                            systemImage: "app.dashed",
                            description: Text(pairingManager.hasPairingFile
                                ? "Hedgehog automatically detects apps installed on the paired device that have JIT entitlement."
                                : "Installed applications will appear here after pairing.")
                        )
                    }
                    ForEach(filteredApps) { app in
                        Button {
                            jitManager.enableJIT(for: app)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "app.fill")
                                    .font(.system(size: 21))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 38, height: 38)
                                    .background(Color(uiColor: .tertiarySystemBackground))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(app.name)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(app.bundleIdentifier)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 8)

                                if jitManager.isProcessing {
                                    ProgressView()
                                } else {
                                    Image(systemName: "bolt.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 5)
                        }
                        .buttonStyle(.plain)
                        .disabled(jitManager.isProcessing || !pairingManager.hasPairingFile)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Hedgehog")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search installed apps")
            .onAppear {
                if pairingManager.hasPairingFile { jitManager.refreshInstalledApps() }
            }
            .onChange(of: pairingManager.hasPairingFile) { _, hasPairing in
                if hasPairing {
                    jitManager.refreshInstalledApps()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        jitManager.refreshInstalledApps()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!pairingManager.hasPairingFile || jitManager.isLoadingApps || jitManager.isProcessing)
                    .accessibilityLabel("Refresh installed apps")
                    Button {
                        isShowingPairingImporter = true
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .accessibilityLabel("Import pairing file")

                    Button {
                        if pairingManager.isPairing {
                            pairingManager.cancelPairing()
                        } else {
                            pairingManager.startOnDevicePairing()
                        }
                    } label: {
                        Image(systemName: pairingManager.isPairing ? "xmark" : "iphone.gen3.radiowaves.left.and.right")
                    }
                    .accessibilityLabel(pairingManager.isPairing ? "Cancel pairing" : "Pair this device")
                }
            }
        }
    }

    private var pairingPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: pairingManager.hasPairingFile ? "checkmark.shield.fill" : "iphone.slash")
                    .font(.title3)
                    .foregroundStyle(pairingManager.hasPairingFile ? .green : .secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(pairingManager.hasPairingFile ? "Device connected" : "Pair your device")
                        .font(.headline)
                    Text(pairingManager.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer()

                if pairingManager.isPairing {
                    ProgressView()
                }
            }

            if let deviceName = pairingManager.pairedDeviceName {
                Label(
                    [deviceName, pairingManager.pairedDeviceModel ?? ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " · "),
                    systemImage: "desktopcomputer"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let pin = pairingManager.pinCode {
                Text(pin)
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }

            HStack(spacing: 10) {
                Button {
                    pairingManager.startOnDevicePairing()
                } label: {
                    Label(pairingManager.isPairing ? "Pairing…" : "Pair device", systemImage: "link")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(pairingManager.isPairing || pairingManager.hasPairingFile)

                if pairingManager.hasPairingFile {
                    if let exportURL = pairingManager.exportURL {
                        ShareLink(item: exportURL) {
                            Image(systemName: "square.and.arrow.up")
                                .frame(minWidth: 38, minHeight: 34)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Share pairing file")
                    }
                } else {
                    Button {
                        isShowingPairingImporter = true
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statusPanel: some View {
        HStack(spacing: 10) {
            if jitManager.isProcessing {
                ProgressView()
            } else {
                Circle()
                    .fill(jitManager.statusMessage.localizedCaseInsensitiveContains("failed") ? .red : .secondary)
                    .frame(width: 8, height: 8)
            }

            Text(jitManager.statusMessage)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
