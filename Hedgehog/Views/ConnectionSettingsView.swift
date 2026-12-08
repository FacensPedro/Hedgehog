import SwiftUI
import UniformTypeIdentifiers

struct ConnectionSettingsView: View {
    @EnvironmentObject private var pairingManager: PairingManager
    @AppStorage(DeviceConnectionSettings.addressKey) private var targetAddress = DeviceConnectionSettings.defaultAddress
    @AppStorage(DeviceConnectionSettings.portKey) private var remotePairingPort = ""
    @AppStorage("silentAudioKeepAliveEnabled") private var silentAudioEnabled = true
    @AppStorage("confirmExternalJITLinks") private var confirmExternalJITLinks = true

    @State private var isShowingPairingImporter = false
    @State private var importError: String?
    @State private var validationMessage: String?

    private let accent = Color.accentColor

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "bolt.square.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, accent.gradient)
                            .font(.system(size: 76))
                            .frame(height: 88)
                        Text("Hedgehog")
                            .font(.title2.weight(.semibold))
                        Text("Lightweight JIT enabler")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .listRowBackground(Color.clear)

                    Link(destination: URL(string: "https://github.com/FacensPedro/Hedgehog")!) {
                        Label("Star on GitHub", systemImage: "star")
                            .foregroundStyle(accent)
                    }
                }

                Section("Pairing File") {
                    Button {
                        pairingManager.startOnDevicePairing()
                    } label: {
                        Label("Pair a Device", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled(pairingManager.isPairing)

                    Button {
                        isShowingPairingImporter = true
                    } label: {
                        Label("Import Pairing File", systemImage: "doc.badge.plus")
                    }

                    if pairingManager.isPairing || !pairingManager.statusMessage.isEmpty {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(pairingManager.hasPairingFile ? .green : .secondary)
                                .frame(width: 7, height: 7)
                            Text(pairingManager.statusMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            if pairingManager.isPairing {
                                Button("Cancel", role: .destructive) {
                                    pairingManager.cancelPairing()
                                }
                                .font(.footnote)
                            }
                        }
                    }
                    if let pin = pairingManager.pinCode {
                        LabeledContent("Pairing PIN", value: pin)
                            .font(.title3.monospacedDigit())
                    }
                }

                Section {
                    Toggle(isOn: $silentAudioEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Silent Audio")
                            Text("Plays inaudible audio so iOS keeps Hedgehog running during JIT and pairing sessions.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: silentAudioEnabled) { _, enabled in
                        PairingBackgroundAudioKeepAlive.shared.setEnabled(enabled)
                    }
                } header: {
                    Text("Background Keep-Alive")
                }

                Section("Behavior") {
                    Toggle(isOn: $confirmExternalJITLinks) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Confirm JIT Links")
                            Text("Ask before external links enable JIT or run scripts.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    HStack {
                        Text("Target Device IP")
                        Spacer()
                        TextField("10.7.0.1", text: $targetAddress)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.decimalPad)
                            .frame(maxWidth: 180)
                    }

                    HStack {
                        Text("Remote Pairing Port")
                        Spacer()
                        TextField("Bonjour (49152)", text: $remotePairingPort)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                            .frame(maxWidth: 180)
                    }

                    if let validationMessage {
                        Label(validationMessage, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Leave the port empty to discover it automatically through Bonjour. Changes are saved on this device.")
                }

                Section("Help") {
                    Link(destination: URL(string: "https://github.com/FacensPedro/Hedgehog")!) {
                        Label("Hedgehog Documentation", systemImage: "questionmark.circle")
                    }
                    Link(destination: URL(string: "https://github.com/StikDebug/StikDebug")!) {
                        Label("StikDebug Compatibility", systemImage: "globe")
                    }
                }

                Section {
                    Button("Restore Defaults", role: .destructive) {
                        targetAddress = DeviceConnectionSettings.defaultAddress
                        remotePairingPort = ""
                        silentAudioEnabled = true
                        confirmExternalJITLinks = true
                        PairingBackgroundAudioKeepAlive.shared.setEnabled(true)
                        validationMessage = nil
                    }
                }

                Section {
                    HStack {
                        Spacer()
                        Text(versionFooter)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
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
            .alert("Pairing File Import Failed", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .onAppear {
                PairingBackgroundAudioKeepAlive.shared.setEnabled(silentAudioEnabled)
                validateConnectionSettings()
            }
            .onChange(of: targetAddress) { _, _ in validateConnectionSettings() }
            .onChange(of: remotePairingPort) { _, _ in validateConnectionSettings() }
        }
    }

    private var versionFooter: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let os = UIDevice.current.systemVersion
        return "Version \(version) · iOS \(os)"
    }

    private func validateConnectionSettings() {
        let address = targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let port = remotePairingPort.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DeviceConnectionSettings.isValidIPv4(address) else {
            validationMessage = "Enter a valid IPv4 address."
            return
        }
        if !port.isEmpty && (UInt16(port) == nil || UInt16(port) == 0) {
            validationMessage = "Port must be between 1 and 65535."
            return
        }
        validationMessage = nil
    }
}
