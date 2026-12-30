import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let host: Host
    @State private var isErasing = false
    @State private var isPairing = false
    @State private var isDeciding = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                strap
                Section {
                    Toggle("Journal und Stimmung", isOn: $model.isMoodEnabled.animation()).tint(Color(hex: 0x1FB457))
                } footer: { Group {
                    Text(model.isMoodEnabled ? "Stimmung, Dankbarkeit und Notizen, dazu jeden Tag dein eigener Vibe. Niemand erinnert dich daran."
                        : "Das Journal taucht nirgends mehr auf. Deine bisherigen Einträge bleiben erhalten, falls du es wieder einschaltest.")
                }.foregroundStyle(Color.muted) }
                if model.source == .strap {
                    Section {
                        NavigationLink { ServerView(model: model) } label: {
                            LabeledContent("Datensicherung", value: ServerView.summary(model.server))
                        }
                        if model.server.isSignedIn {
                            NavigationLink("Mit deiner KI verbinden") { ConnectView(server: model.server) }
                            Toggle("Live-Einblick", isOn: $model.isWatched).tint(Color(hex: 0x1FB457))
                        }
                    } header: { Text("Datensicherung und KI") } footer: { Group {
                        if model.server.isSignedIn { Text("Mit Live-Einblick geht alles, was dein Band sendet, sofort an deinen Server, dazu die Messwerte der letzten drei Tage. Dort kannst du es im Terminal mitlesen.") }
                    }.foregroundStyle(Color.muted) }
                }
                Section {
                    NavigationLink { BodyForm(model: model) } label: { LabeledContent("Körperdaten", value: BodyForm.summary(model.body)) }
                    if model.day(model.currentKey).steps == nil, model.source == .strap {
                        Button(model.areStepsDenied ? "Schritte: Zugriff in den Einstellungen erlauben" : "Schritte vom iPhone übernehmen") {
                            if model.areStepsDenied { openURL(URL(string: UIApplication.openSettingsURLString)!) } else { model.enableSteps() }
                        }
                    }
                } footer: { Text("Maximalpuls bestimmt Zonen und Belastung. Gewicht, Größe, Alter und Geschlecht braucht nur die Kalorienrechnung.").foregroundStyle(Color.muted) }
                Section {
                    if model.source == .strap {
                        Button("Beispieldaten ansehen") { switchSource(.sample) }
                        Button("Alles auf diesem iPhone löschen", role: .destructive) { isErasing = true }
                    } else {
                        Button("Demo beenden") { switchSource(.strap) }
                    }
                } footer: { Group {
                    if model.source == .strap { Text("Beispieldaten liegen getrennt. Deine eigenen Daten bleiben, wie sie sind.") }
                }.foregroundStyle(Color.muted) }
                Section {
                    LabeledContent("Version", value: Self.version)
                    Button("Quellcode auf GitHub") { openURL(URL(string: "https://github.com/vibelabsdotto/vibehealth")!) }
                } header: { Text("Über VibeHealth") } footer: { Group {
                    Text("Ein offenes Projekt unter MIT-Lizenz. Das Wissen über das Band stammt aus den Projekten NOOP, my-whoop und OpenStrap. VibeHealth gehört nicht zu WHOOP und ist kein Medizinprodukt.")
                }.foregroundStyle(Color.muted) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("Einstellungen")
            .scrollEdgeEffectStyle(.soft, for: .top)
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
                Text("Messwerte und Journal verschwinden von diesem iPhone. Die Kopie auf deinem Server bleibt, du kannst sie dort eigens löschen.")
            }
            .sheet(isPresented: $isPairing) { PairingView(model: model) }
            .sheet(isPresented: $isDeciding) { OldMemorySheet(model: model) }
        }
        .foregroundStyle(Color.ink)
        .tint(Color.ink)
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
                if model.oldMemory != nil {
                    Button("Alte Daten auf dem Band") { isDeciding = true }
                } else if let receiving = model.receiving {
                    LabeledContent("Überträgt gerade", value: String(localized: "bis \(StatusLine.moment(receiving.reached))")).monospacedDigit()
                } else {
                    LabeledContent("Letzte Übertragung", value: model.lastSync.map(StatusLine.moment) ?? String(localized: "noch keine"))
                }
                if model.phase == .connected {
                    if model.isReceivingOldMemory { Button("Übertragung stoppen", action: model.stopTransfer) }
                    if model.receiving == nil, model.oldMemory == nil { Button("Jetzt übertragen", action: model.sync) }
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
