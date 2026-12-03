import SwiftUI

struct ConnectionSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DeviceConnectionSettings.addressKey) private var targetAddress = DeviceConnectionSettings.defaultAddress
    @AppStorage(DeviceConnectionSettings.portKey) private var remotePairingPort = ""

    @State private var validationMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("IPv4 address", text: $targetAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.decimalPad)

                    TextField("Remote Pairing port (optional)", text: $remotePairingPort)
                        .keyboardType(.numberPad)
                } header: {
                    Text("iDevice Connection")
                } footer: {
                    Text("The default address is 10.7.0.1. Leave the port empty to discover it through Bonjour. Set a port only when automatic discovery is unavailable.")
                }

                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Use Defaults", role: .destructive) {
                        targetAddress = DeviceConnectionSettings.defaultAddress
                        remotePairingPort = ""
                        validationMessage = nil
                    }
                }
            }
            .navigationTitle("Connection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        guard DeviceConnectionSettings.isValidIPv4(targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                            validationMessage = "Enter a valid IPv4 address."
                            return
                        }

                        let normalizedPort = remotePairingPort.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !normalizedPort.isEmpty &&
                            (UInt16(normalizedPort) == nil || UInt16(normalizedPort) == 0) {
                            validationMessage = "The port must be a number from 1 to 65535."
                            return
                        }

                        targetAddress = targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                        remotePairingPort = normalizedPort
                        validationMessage = nil
                        dismiss()
                    }
                }
            }
        }
    }
}
