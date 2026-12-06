import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Tab: Hashable {
        case jit
        case tools
        case settings
    }

    @EnvironmentObject private var jitManager: JITManager
    @EnvironmentObject private var pairingManager: PairingManager

    @State private var selectedTab: Tab = .jit
    @State private var searchText = ""
    @State private var isShowingPairingImporter = false
    @State private var importError: String?
    @State private var isShowingInitialConnectionError = false
    @AppStorage("didShowInitialConnectionPrompt") private var didShowInitialConnectionPrompt = false
    @AppStorage("recentAppBundleIdentifier") private var recentAppBundleIdentifier = ""
    @AppStorage("recentAppName") private var recentAppName = ""

    private let surfaceColor = Color(uiColor: .secondarySystemBackground)

    private var filteredApps: [SupportedApp] {
        let apps = jitManager.installedApps.filter { !SupportedApp.isHedgehog($0) }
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
        .onAppear {
            guard !didShowInitialConnectionPrompt else { return }
            didShowInitialConnectionPrompt = true
            if !pairingManager.hasPairingFile {
                isShowingInitialConnectionError = true
            }
        }
        .alert("Connection Error", isPresented: $isShowingInitialConnectionError) {
            Button("Cancel", role: .cancel) {}
            Button("Try Again") {
                if pairingManager.hasPairingFile {
                    jitManager.refreshInstalledApps()
                } else {
                    pairingManager.startOnDevicePairing()
                }
            }
        } message: {
            Text(initialConnectionMessage)
        }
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
                    recentAppPanel
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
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
                            recentAppBundleIdentifier = app.bundleIdentifier
                            recentAppName = app.name
                            jitManager.enableJIT(for: app)
                        } label: {
                            HStack(spacing: 14) {
                                AppIconView(bundleIdentifier: app.bundleIdentifier, size: 48)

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
                if SupportedApp.isHedgehog(recentAppBundleIdentifier, name: recentAppName) {
                    recentAppBundleIdentifier = ""
                    recentAppName = ""
                }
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

    private var recentAppPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recently opened")
                    .font(.headline)
                Spacer()
                if jitManager.isProcessing {
                    ProgressView()
                }
            }

            if recentAppBundleIdentifier.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(width: 52, height: 52)
                        .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No recently opened apps")
                            .font(.subheadline.weight(.semibold))
                        Text("Apps you select for JIT will appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 12) {
                    AppIconView(bundleIdentifier: recentAppBundleIdentifier, size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(recentAppName.isEmpty ? recentAppBundleIdentifier : recentAppName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(recentAppBundleIdentifier)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button {
                        let app = SupportedApp(
                            name: recentAppName.isEmpty ? recentAppBundleIdentifier : recentAppName,
                            bundleIdentifier: recentAppBundleIdentifier,
                            urlScheme: ""
                        )
                        jitManager.enableJIT(for: app)
                    } label: {
                        Image(systemName: "bolt.fill")
                            .font(.headline)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(jitManager.isProcessing || !pairingManager.hasPairingFile)
                    .accessibilityLabel("Enable JIT for recently opened app")
                }
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(pairingManager.hasPairingFile ? .green : .orange)
                    .frame(width: 7, height: 7)
                Text(pairingManager.hasPairingFile ? "Device paired" : "Device not paired")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !pairingManager.hasPairingFile {
                    Button("Pair device") {
                        pairingManager.startOnDevicePairing()
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(pairingManager.isPairing)
                }
            }
            if pairingManager.isPairing || !pairingManager.statusMessage.isEmpty {
                Text(pairingManager.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if let pin = pairingManager.pinCode {
                Text(pin)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
            }
            if jitManager.isProcessing || jitManager.statusMessage != "Idle" {
                Text(jitManager.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surfaceColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var initialConnectionMessage: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let systemVersion = UIDevice.current.systemVersion
        let deviceModel = UIDevice.current.localizedModel
        return "Pairing file unavailable.\\nGenerate and place a new pairing file using Settings → Pair a Device, or iloader.\\n\\n\\(version)\\niOS/iPadOS \\(systemVersion)\\n\\(deviceModel)"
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
