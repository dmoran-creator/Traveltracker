import SwiftUI

struct SettingsView: View {
    @Environment(DashboardStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var isOnboarding = false

    @State private var clientID = ""
    @State private var clientSecret = ""
    @State private var saved = false
    @State private var confirmDisconnect = false

    var body: some View {
        @Bindable var store = store
        Form {
            if isOnboarding {
                Section {
                    Text("See your WHOOP recovery, HRV, sleep and strain. This app reads your data straight from WHOOP's official API; nothing goes anywhere else.")
                        .font(.subheadline)
                }
            }

            Section {
                TextField("Client ID", text: $clientID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Client secret", text: $clientSecret)
                Button(saved ? "Saved" : "Save credentials") {
                    store.service.saveCredentials(clientID: clientID, clientSecret: clientSecret)
                    store.refreshFlags()
                    saved = true
                }
                .disabled(clientID.isEmpty || clientSecret.isEmpty)
            } header: {
                Text("WHOOP developer app")
            } footer: {
                Text("Create an app on the WHOOP Developer Dashboard (developer-dashboard.whoop.com) and copy its client ID and secret here. They are stored in this iPhone's Keychain.")
            }

            Section {
                HStack {
                    Text(WhoopService.redirectURI).font(.body.monospaced())
                    Spacer()
                    Button {
                        UIPasteboard.general.string = WhoopService.redirectURI
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .accessibilityLabel("Copy redirect URL")
                }
            } header: {
                Text("Redirect URL")
            } footer: {
                Text("Add this exact redirect URL to your app on the WHOOP Developer Dashboard, with the scopes read:recovery, read:sleep, read:cycles, read:workout, read:profile and read:body_measurement.")
            }

            Section("Account") {
                if store.isConnected {
                    Label("Connected to WHOOP", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Palette.goodText)
                    Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                } else {
                    Button {
                        Task { await store.connect() }
                    } label: {
                        Label("Connect WHOOP", systemImage: "link")
                    }
                    .disabled(!store.isConfigured)
                }
                if let error = store.error {
                    Text(error).font(.footnote).foregroundStyle(Palette.badText)
                }
            }

            Section {
                Toggle("Demo mode", isOn: $store.demoMode)
            } footer: {
                Text("Shows simulated data so you can try the app without a WHOOP developer app.")
            }
        }
        .navigationTitle(isOnboarding ? "WHOOP Dashboard" : "Settings")
        .toolbar {
            if !isOnboarding {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .confirmationDialog("Disconnect from WHOOP?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await store.disconnect() } }
        } message: {
            Text("This removes the saved sign-in and revokes this app's access on WHOOP.")
        }
        .onAppear {
            clientID = store.service.clientID
            clientSecret = store.service.clientSecret
        }
        .onChange(of: clientID) { saved = false }
        .onChange(of: clientSecret) { saved = false }
    }
}
