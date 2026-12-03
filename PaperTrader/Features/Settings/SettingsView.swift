import SwiftUI

struct SettingsView: View {
    @State var model: SettingsViewModel

    var body: some View {
        Form {
            Section(String(localized: "Account")) {
                Button(role: .destructive) {
                    model.requestReset()
                } label: {
                    if model.resetState == .resetting {
                        ProgressView()
                    } else {
                        Text(String(localized: "Reset Account"))
                    }
                }
                .disabled(model.resetState == .resetting)
                .accessibilityIdentifier("settings.reset")
            }
            Section {
                Toggle(
                    String(localized: "Require Face ID"),
                    isOn: Binding(get: { model.isAppLockEnabled }, set: { model.setAppLock($0) })
                )
                    .accessibilityIdentifier("settings.appLock")
            } header: {
                Text(String(localized: "Security"))
            } footer: {
                Text(String(localized: "Locks the app with Face ID or Touch ID when it opens."))
            }
            Section {
                NavigationLink(String(localized: "About")) { AboutView(dataSource: model.dataSource) }
                    .accessibilityIdentifier("settings.about")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "Settings"))
        .onAppear { model.load() }
        .confirmationDialog(
            String(localized: "Reset your account?"),
            isPresented: Binding(get: { model.resetState == .confirming }, set: { if !$0 { model.cancelReset() } }),
            titleVisibility: .visible
        ) {
            Button(String(localized: "Reset to $10,000"), role: .destructive) { Task { await model.confirmReset() } }
                .accessibilityIdentifier("settings.confirmReset")
            Button(String(localized: "Cancel"), role: .cancel) { model.cancelReset() }
        } message: {
            Text(String(localized: "This deletes your trade history and restores $10,000.00 and 0 BTC. It can't be undone."))
        }
        .toast($model.message)
    }
}

struct AboutView: View {
    let dataSource: String

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Text("PaperTrader").font(.title2.bold())
                    Text(String(localized: "Practice trading bitcoin against US dollars with live prices and simulated money."))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Theme.Spacing.small)
            }
            Section {
                LabeledContent(String(localized: "Data"), value: dataSource)
                    .accessibilityIdentifier("about.dataSource")
                LabeledContent(String(localized: "Version"), value: Self.version)
            } footer: {
                Text(String(localized: "Trades are simulated on this device. No real money or orders are involved."))
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(String(localized: "About"))
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

#if DEBUG
#Preview("About") {
    NavigationStack { AboutView(dataSource: "Market data: Binance public API") }.background(AppBackground())
}
#endif
