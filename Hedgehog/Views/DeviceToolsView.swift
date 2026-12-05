import SwiftUI
import UniformTypeIdentifiers

struct DeviceToolsView: View {
    private enum ToolTab: String, CaseIterable, Identifiable {
        case logs = "Logs"
        case processes = "Processes"
        case signing = "Signing"
        case compatibility = "Compatibility"

        var id: String { rawValue }
    }

    @EnvironmentObject private var pairingManager: PairingManager
    @StateObject private var diagnostics = DiagnosticsCenter.shared
    @State private var selectedSection: ToolTab = .logs
    @State private var processes: [DeviceProcessInfo] = []
    @State private var isLoadingProcesses = false
    @State private var processError: String?
    @State private var selectedProcess: DeviceProcessInfo?
    @State private var profile: ProvisioningProfileInfo?
    @State private var profileError: String?
    @State private var isShowingScriptImporter = false
    @State private var scriptMessage: String?

    private let bundledScripts = ScriptStore.bundledScriptNames

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        logsPanel
                            .navigationTitle("Console")
                            .navigationBarTitleDisplayMode(.inline)
                            .onAppear { selectedSection = .logs }
                    } label: {
                        toolRow(title: "Console", detail: "Hedgehog runtime events", symbol: "terminal")
                    }

                    NavigationLink {
                        processesPanel
                            .navigationTitle("Processes")
                            .navigationBarTitleDisplayMode(.inline)
                            .onAppear {
                                selectedSection = .processes
                                refreshProcesses()
                            }
                    } label: {
                        toolRow(title: "Processes", detail: "Inspect and manage running processes", symbol: "rectangle.stack.person.crop")
                    }

                    NavigationLink {
                        signingPanel
                            .navigationTitle("Signing")
                            .navigationBarTitleDisplayMode(.inline)
                            .onAppear {
                                selectedSection = .signing
                                loadProvisioningProfile()
                            }
                    } label: {
                        toolRow(title: "Signing", detail: "Provisioning profile and validity", symbol: "checkmark.seal")
                    }

                    NavigationLink {
                        compatibilityPanel
                            .navigationTitle("Compatibility")
                            .navigationBarTitleDisplayMode(.inline)
                            .onAppear { selectedSection = .compatibility }
                    } label: {
                        toolRow(title: "Compatibility", detail: "StikDebug protocol and bundled scripts", symbol: "arrow.left.arrow.right")
                    }

                    NavigationLink {
                        ScriptLibraryView()
                    } label: {
                        toolRow(title: "Scripts", detail: "Manage built-in and imported JavaScript", symbol: "curlybraces")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        refreshCurrentSection()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoadingProcesses)
                    .accessibilityLabel("Refresh current tool")
                }
            }
            .onAppear {
                diagnostics.record("Device tools opened", category: "UI")
            }
            .confirmationDialog(
                "Terminate process?",
                isPresented: Binding(
                    get: { selectedProcess != nil },
                    set: { if !$0 { selectedProcess = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Terminate", role: .destructive) {
                    terminateSelectedProcess()
                }
                Button("Cancel", role: .cancel) {
                    selectedProcess = nil
                }
            } message: {
                if let selectedProcess {
                    Text("Terminate \\(selectedProcess.name) (PID \\(selectedProcess.pid)) on the paired device?")
                }
            }
            .fileImporter(
                isPresented: $isShowingScriptImporter,
                allowedContentTypes: [.javaScript, .plainText],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        let saved = try ScriptStore.importScript(from: url)
                        scriptMessage = "Imported \\(saved.lastPathComponent)"
                        diagnostics.record("Imported script \\(saved.lastPathComponent)", level: .success, category: "Scripts")
                    } catch {
                        scriptMessage = error.localizedDescription
                        diagnostics.record(error.localizedDescription, level: .error, category: "Scripts")
                    }
                case .failure(let error):
                    scriptMessage = error.localizedDescription
                }
            }
        }
    }

    private func toolRow(title: String, detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
        }
        .padding(.vertical, 3)
    }

    private var logsPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("\(diagnostics.entries.count) events")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                ShareLink(item: diagnostics.exportText.isEmpty ? "No diagnostic events." : diagnostics.exportText) {
                    Label("Export", systemImage: "square.and.arrow.up")
                        .font(.caption)
                }
                Button("Clear", role: .destructive) {
                    diagnostics.clear()
                }
                .font(.caption)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)

            if diagnostics.entries.isEmpty {
                ContentUnavailableView(
                    "No diagnostic events",
                    systemImage: "doc.text.magnifyingglass",
                    description: Text("Hedgehog records pairing, connection, script and JIT events while the app is running.")
                )
            } else {
                List(diagnostics.entries.reversed()) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.level.rawValue)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(levelColor(entry.level))
                            Text(entry.category)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Text(entry.date, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(entry.message)
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.plain)
            }

            Text("These are Hedgehog runtime events, not a full system-wide iOS log stream. iOS restricts access to other apps' private logs.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding()
        }
    }

    private var processesPanel: some View {
        Group {
            if !pairingManager.hasPairingFile {
                ContentUnavailableView("Pair your device first", systemImage: "iphone.slash")
            } else if isLoadingProcesses {
                ProgressView("Reading running processes…")
            } else if let processError {
                ContentUnavailableView("Could not read processes", systemImage: "exclamationmark.triangle", description: Text(processError))
            } else if processes.isEmpty {
                ContentUnavailableView("No processes returned", systemImage: "list.bullet")
            } else {
                List(processes) { process in
                    Button {
                        selectedProcess = process
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(process.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("PID \(process.pid)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Text(process.executablePath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) {
                            selectedProcess = process
                        } label: {
                            Label("Terminate process", systemImage: "xmark.circle")
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .overlay(alignment: .bottom) {
            if let processError {
                Text(processError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding()
            }
        }
    }

    private var signingPanel: some View {
        List {
            Section("Hedgehog signing profile") {
                if let profile {
                    LabeledContent("Profile", value: profile.name)
                    LabeledContent("Team ID", value: profile.teamIdentifier)
                    LabeledContent("Application ID", value: profile.applicationIdentifier)
                    LabeledContent("Debug entitlement", value: profile.allowsDebugging ? "Enabled" : "Disabled")
                    LabeledContent("Expires", value: profile.expirationDate.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Validity", value: profile.isExpired ? "Expired" : "Valid")
                        .foregroundStyle(profile.isExpired ? .red : .green)
                    if !profile.isExpired && profile.daysUntilExpiration <= 14 {
                        Label("The provisioning profile expires soon.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                } else if let profileError {
                    Text(profileError)
                        .foregroundStyle(.secondary)
                    Text("The profile may be absent from unsigned or ad-hoc builds.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }

            Section("Scope") {
                Text("This screen inspects the provisioning profile embedded in Hedgehog. iOS does not expose a public API for reading the signing certificate and expiration date of every other installed app. Their individual expiry dates cannot be reported reliably from this app.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    private var compatibilityPanel: some View {
        List {
            Section("Bundled scripts") {
                ForEach(bundledScripts, id: \.self) { name in
                    Label(name, systemImage: "doc.text")
                }
            }

            Section("Imported scripts") {
                let names = ScriptStore.scriptNames()
                if names.isEmpty {
                    Text("No custom scripts imported")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(names, id: \.self) { name in
                        Label(name, systemImage: "curlybraces")
                    }
                }
                Button {
                    isShowingScriptImporter = true
                } label: {
                    Label("Import JavaScript script", systemImage: "plus")
                }
                if let scriptMessage {
                    Text(scriptMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Compatibility protocol") {
                LabeledContent("StikDebug URL", value: "Supported")
                LabeledContent("StikJIT URL", value: "Supported")
                LabeledContent("Hedgehog URL", value: "Supported")
                Text("Script availability does not guarantee that every app is JIT-compatible. The target app must have the required signing entitlement and support the selected script/runtime behavior.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func refreshCurrentSection() {
        switch selectedSection {
        case .logs:
            diagnostics.record("Manual diagnostics refresh", category: "UI")
        case .processes:
            refreshProcesses()
        case .signing:
            loadProvisioningProfile()
        case .compatibility:
            scriptMessage = nil
        }
    }

    private func refreshProcesses() {
        guard pairingManager.hasPairingFile, !isLoadingProcesses else { return }
        isLoadingProcesses = true
        processError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try DeviceProcessService.listProcesses() }
            DispatchQueue.main.async {
                isLoadingProcesses = false
                switch result {
                case .success(let value):
                    processes = value
                    diagnostics.record("Enumerated \(value.count) running processes", level: .success, category: "Processes")
                case .failure(let error):
                    processError = error.localizedDescription
                    diagnostics.record(error.localizedDescription, level: .error, category: "Processes")
                }
            }
        }
    }

    private func terminateSelectedProcess() {
        guard let process = selectedProcess else { return }
        selectedProcess = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try RemoteAppLauncher.killProcess(
                    target: .pid(process.pid),
                    pairingFile: PairingFileStore.validatedURL(),
                    endpoint: DeviceConnectionSettings.currentEndpoint()
                )
            }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    diagnostics.record("Terminated \(process.name), PID \(process.pid)", level: .success, category: "Processes")
                    refreshProcesses()
                case .failure(let error):
                    diagnostics.record("Could not terminate PID \(process.pid): \(error.localizedDescription)", level: .error, category: "Processes")
                    processError = error.localizedDescription
                }
            }
        }
    }

    private func loadProvisioningProfile() {
        do {
            profile = try ProvisioningProfileInfo.loadEmbeddedProfile()
            profileError = profile == nil ? "No embedded provisioning profile was found in this build." : nil
        } catch {
            profile = nil
            profileError = error.localizedDescription
        }
    }

    private func levelColor(_ level: DiagnosticLevel) -> Color {
        switch level {
        case .info: return .secondary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        }
    }
}