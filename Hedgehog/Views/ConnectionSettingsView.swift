import SwiftUI

struct ConnectionSettingsView: View {
    @EnvironmentObject private var pairingManager: PairingManager
    @AppStorage(DeviceConnectionSettings.addressKey) private var targetAddress = DeviceConnectionSettings.defaultAddress
    @AppStorage(DeviceConnectionSettings.portKey) private var remotePairingPort = ""

    @State private var validationMessage: String?
    @State private var saveStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        if pairingManager.isPairing {
                            pairingManager.cancelPairing()
                        } else {
                            pairingManager.startOnDevicePairing()
                        }
                    } label: {
                        Label(
                            pairingManager.isPairing ? "Cancel Pairing" : "Pair a Device",
                            systemImage: pairingManager.isPairing ? "xmark.circle" : "iphone.gen3.radiowaves.left.and.right"
                        )
                    }
                    .disabled(pairingManager.isPairing && pairingManager.pinCode != nil)

                    if pairingManager.isPairing || !pairingManager.statusMessage.isEmpty {
                        Text(pairingManager.statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let pin = pairingManager.pinCode {
                        Text(pin)
                            .font(.title2.monospacedDigit().weight(.semibold))
                    }
                } header: {
                    Text("Pair a Device")
                } footer: {
                    Text("Create a StikDebug-compatible pairing file with a nearby iPhone or iPad. You can also import an existing pairing file.")
                }

                Section {
                    TextField("IPv4 address", text: $targetAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.decimalPad)

                    TextField("Remote Pairing port", text: $remotePairingPort)
                        .keyboardType(.numberPad)
                } header: {
                    Text("Device Connection")
                } footer: {
                    Text("The default address is 10.7.0.1. Leave the port empty to discover it automatically through Bonjour. Set a port only when automatic discovery is unavailable.")
                }

                if let validationMessage {
                    Section {
                        Label(validationMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                if let saveStatus {
                    Section {
                        Label(saveStatus, systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                    }
                }

                Section {
                    Button("Restore Defaults", role: .destructive) {
                        targetAddress = DeviceConnectionSettings.defaultAddress
                        remotePairingPort = ""
                        validationMessage = nil
                        saveStatus = "Default connection settings restored."
                    }
                } footer: {
                    Text("Connection settings are stored locally on this device.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        saveSettings()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func saveSettings() {
        let normalizedAddress = targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard DeviceConnectionSettings.isValidIPv4(normalizedAddress) else {
            validationMessage = "Enter a valid IPv4 address."
            saveStatus = nil
            return
        }

        let normalizedPort = remotePairingPort.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedPort.isEmpty &&
            (UInt16(normalizedPort) == nil || UInt16(normalizedPort) == 0) {
            validationMessage = "The port must be a number from 1 to 65535."
            saveStatus = nil
            return
        }

        targetAddress = normalizedAddress
        remotePairingPort = normalizedPort
        validationMessage = nil
        saveStatus = "Connection settings saved."
    }
}
