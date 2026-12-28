import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let host: Host
    @State private var isErasing = false
    @State private var isPairing = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model
        let palette = Palette[Weather(score: model.day(model.currentKey).score)]
        NavigationStack {
            Form {
                strap
                Section {
                    Toggle("Stimmung festhalten", isOn: $model.isMoodEnabled.animation())
                } footer: {
                    Text(model.isMoodEnabled ? "Du kannst jederzeit einen Eintrag machen. Niemand erinnert dich daran."
                        : "Stimmung taucht nirgends mehr auf. Deine bisherigen Einträge bleiben erhalten, falls du es wieder einschaltest.")
                }
                if model.source == .strap {
                    Section("Server und KI") {
                        NavigationLink { ServerView(model: model) } label: {
                            LabeledContent("Dein Server", value: ServerView.summary(model.server))
                        }
                        if model.server.isSignedIn {
                            NavigationLink("Mit deiner KI verbinden") { ConnectView(server: model.server) }
                        }
                    }
                }
                Section {
                    Stepper(value: $model.body.maximumRate, in: 150...220, step: 1) {
                        LabeledContent("Maximalpuls", value: "\(Int(model.body.maximumRate)) bpm")
                    }
                } footer: {
                    Text("Bestimmt Zonen und Belastung. Ohne Messung passt 220 minus Alter als Anfang. Wird ein höherer Puls gemessen, zählt der.")
                }
                Section {
                    if model.source == .strap {
                        Button("Beispieldaten ansehen") { switchSource(.sample) }
                        Button("Alles auf diesem iPhone löschen", role: .destructive) { isErasing = true }
                    } else {
                        Button("Demo beenden") { switchSource(.strap) }
                    }
                } footer: {
                    if model.source == .strap { Text("Beispieldaten liegen getrennt. Deine eigenen Daten bleiben, wie sie sind.") }
                }
                Section {
                    LabeledContent("Version", value: Self.version)
                    Button("Quellcode auf GitHub") { openURL(URL(string: "https://github.com/vibelabsdotto/vibehealth")!) }
                } header: { Text("Über VibeHealth") } footer: {
                    Text("Ein offenes Projekt unter MIT-Lizenz. Das Wissen über das Band stammt aus den Projekten NOOP und my-whoop. VibeHealth gehört nicht zu WHOOP und ist kein Medizinprodukt.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(palette.ground)
            .navigationTitle("Einstellungen")
            .toolbarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fertig", systemImage: "xmark") { dismiss() } } }
            .confirmationDialog("Alles auf diesem iPhone löschen?", isPresented: $isErasing, titleVisibility: .visible) {
                Button("Alles löschen", role: .destructive) {
                    Task {
                        await model.server.signOut()
                        await model.eraseEverything()
                        dismiss()
                    }
                }
            } message: {
                Text("Messwerte, Stimmung und Notizen verschwinden von diesem iPhone. Die Kopie auf deinem Server bleibt, du kannst sie dort eigens löschen.")
            }
            .sheet(isPresented: $isPairing) { PairingView(model: model) }
        }
        .environment(\.palette, palette)
        .tint(palette.accent)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] ?? "") (\(info?["CFBundleVersion"] ?? ""))"
    }

    private func switchSource(_ source: AppModel.Source) {
        dismiss()
        Task { await host.open(source) }
    }

    // MARK: Strap

    @ViewBuilder private var strap: some View {
        Section("Band") {
            if let name = model.strapName {
                LabeledContent(name, value: phase)
                if let battery = model.battery, model.phase == .connected {
                    LabeledContent("Akku", value: model.isCharging ? String(localized: "\(Int(battery)) %, lädt") : "\(Int(battery)) %")
                }
                LabeledContent("Letzte Übertragung", value: model.lastSync.map(StatusLine.moment) ?? String(localized: "noch keine"))
                if model.phase == .connected {
                    Button(model.receiving == nil ? "Jetzt übertragen" : "Überträgt gerade …", action: model.sync).disabled(model.receiving != nil)
                    Button("Band vibrieren lassen", action: model.buzz)
                }
                if model.source == .strap { Button("Band trennen", role: .destructive, action: model.forgetStrap) }
            } else {
                Button("Band verbinden") { isPairing = true }
            }
        }
    }

    private var phase: String {
        switch model.phase {
        case .connected: model.isWorn ? String(localized: "Verbunden") : String(localized: "Nicht am Handgelenk")
        case .connecting: String(localized: "Verbindet …")
        case .away: String(localized: "Nicht in der Nähe")
        case .bluetoothOff: String(localized: "Bluetooth ist aus")
        case .bluetoothDenied: String(localized: "Kein Zugriff auf Bluetooth")
        case .refused, .shared: String(localized: "An anderer App")
        default: String(localized: "Getrennt")
        }
    }
}
