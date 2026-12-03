import SwiftUI

struct ContentView: View {
    @StateObject private var jitManager = JITManager()
    @State private var supportedApps = SupportedApp.defaultList
    @State private var searchText = ""

    private let buttonColor = Color(red: 0.16, green: 0.16, blue: 0.18)

    var filteredApps: [SupportedApp] {
        if searchText.isEmpty {
            return supportedApps
        }
        return supportedApps.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.bundleIdentifier.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 16) {
                    statusHeader

                    List {
                        ForEach(filteredApps) { app in
                            Button {
                                jitManager.enableJIT(for: app)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(app.name)
                                            .font(.headline)
                                            .foregroundColor(.white)
                                        Text(app.bundleIdentifier)
                                            .font(.caption)
                                            .foregroundColor(.gray)
                                    }
                                    Spacer()
                                    Text(app.category)
                                        .font(.caption2)
                                        .foregroundColor(.white.opacity(0.8))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.black.opacity(0.5))
                                        .cornerRadius(6)
                                }
                                .padding()
                                .background(buttonColor)
                                .cornerRadius(12)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.black)
                            .listRowSeparator(.hidden)
                            .disabled(jitManager.isProcessing)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                .padding(.top, 8)
            }
            .navigationTitle("Hedgehog")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $searchText, prompt: "Search supported apps")
        }
    }

    private var statusHeader: some View {
        HStack {
            Circle()
                .fill(jitManager.activeTunnel ? Color.green : Color.gray)
                .frame(width: 10, height: 10)
            Text(jitManager.statusMessage)
                .font(.subheadline)
                .foregroundColor(.white)
                .lineLimit(1)
            Spacer()
            if jitManager.isProcessing {
                ProgressView()
                    .tint(.white)
            }
        }
        .padding()
        .background(buttonColor)
        .cornerRadius(12)
        .padding(.horizontal)
    }
}
