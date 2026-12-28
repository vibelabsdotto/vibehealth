import SwiftUI

/// First contact: fog, a strap, your pulse, then the view clears.
struct OnboardingView: View {
    let model: AppModel
    let host: Host
    private enum Step { case welcome, pairing, mood }
    @State private var step = Step.welcome

    var body: some View {
        let palette = Palette[.fog]
        VStack(spacing: 0) {
            Landscape(scene: .empty, day: Day(key: .today), isLive: model.heartbeat != nil, beat: model.lastHeartbeat, fog: fog, isInteractive: false)
            Group {
                switch step {
                case .welcome: welcome
                case .pairing: PairingSteps(model: model) { step = .mood }
                case .mood: mood
                }
            }
            .padding(.horizontal, Layout.margin)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.ground)
        }
        .ignoresSafeArea(edges: .top)
        .background(palette.ground)
        .animation(.easeInOut(duration: 0.35), value: step)
        .animation(.easeInOut(duration: 0.9), value: fog)
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.accent)
    }

    private var fog: Double {
        if let progress = model.receivingProgress { return 0.55 * (1 - progress) }
        return step == .mood ? 0 : model.heartbeat != nil ? 0.55 : model.phase == .searching ? 0.8 : 1
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Noch ist hier Nebel.").font(.largeTitle.weight(.bold).width(.condensed))
            Text("Verbinde dein WHOOP-Band, dann wird daraus dein Tag.").font(.sentence)
            Spacer(minLength: 12)
            Button("Band verbinden") { step = .pairing; model.search() }.buttonStyle(.prominent)
            Button("Erst mal umsehen") { Task { await host.open(.sample) } }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
        }
        .padding(.top, 14)
        .transition(.opacity)
    }

    private var mood: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Auch festhalten, wie's dir geht?").font(.title.weight(.bold).width(.condensed))
            Text("Ein Wisch pro Tag, dazu ein Satz, wenn du magst. Ohne das zeigt die App nur deinen Körper. Ändern kannst du es jederzeit.").font(.body)
            Spacer(minLength: 12)
            Button("Ja") { finish(mood: true) }.buttonStyle(.prominent)
            Button("Nein, weglassen") { finish(mood: false) }.font(.headline).frame(maxWidth: .infinity, minHeight: 48)
        }
        .padding(.top, 14)
        .transition(.opacity)
    }

    private func finish(mood: Bool) {
        model.isMoodEnabled = mood
        model.hasFinishedSetup = true
    }
}

/// Pairing later on, from the settings.
struct PairingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    var body: some View {
        NavigationStack {
            PairingSteps(model: model) { dismiss() }
                .padding(.horizontal, Layout.margin)
                .padding(.bottom, 12)
                .foregroundStyle(palette.text)
                .background(palette.ground)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Abbrechen", systemImage: "xmark") { model.stopSearching(); dismiss() } } }
        }
        .presentationDetents([.medium])
        .onAppear { model.search() }
    }
}

struct PairingSteps: View {
    let model: AppModel
    var done: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case .bluetoothOff:
                message("Bluetooth ist aus.", "Schalt es ein, dann geht's von allein weiter.")
            case .bluetoothDenied:
                message("VibeHealth darf Bluetooth nicht nutzen.", "Ohne Bluetooth erreicht die App dein Band nicht.")
                Spacer(minLength: 12)
                Button("Einstellungen öffnen") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.prominent)
            case .unsupported:
                message("Dieses Gerät kann kein Bluetooth LE.", "Damit lässt sich kein Band verbinden.")
            case .notFound:
                message("Kein Band gefunden.", "Ist es geladen und in der Nähe? Eine andere App mit Zugriff auf dein Band muss geschlossen sein.")
                Spacer(minLength: 12)
                Button("Nochmal suchen", action: model.search).buttonStyle(.prominent)
            case let .shared(id, name):
                message("Dein Band hängt noch an einer anderen App.", "Schließ die WHOOP-App ganz, auch NOOP, falls du es nutzt. Dann verbinde \(name).")
                Spacer(minLength: 12)
                Button("Jetzt verbinden") { model.choose(id) }.buttonStyle(.prominent)
                Button("Nochmal suchen", action: model.search).font(.headline).frame(maxWidth: .infinity, minHeight: 48)
            case let .found(id, name):
                message("Band gefunden.", "\(name)")
                Spacer(minLength: 12)
                Button("Verbinden") { model.choose(id) }.buttonStyle(.prominent)
            case .refused:
                message("Dein Band lässt mich noch nicht rein.", "Es ist an eine andere App gebunden. Schließ die WHOOP-App ganz und versuch es noch einmal.")
                Spacer(minLength: 12)
                Button("Nochmal versuchen", action: model.search).buttonStyle(.prominent)
            case .connecting, .away:
                message("Verbinde …", "Falls iOS nach der Kopplung fragt, tipp auf Koppeln.")
            case .connected: connected
            case .idle, .searching:
                message("Suche dein Band …", "Leg es an oder halt es ans iPhone.")
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.3), value: model.phase)
        .sensoryFeedback(.success, trigger: model.phase) { $1 == .connected }
    }

    private func message(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title.weight(.bold).width(.condensed))
            Text(text).font(.body).foregroundStyle(palette.secondary)
        }
        .transition(.opacity)
    }

    @ViewBuilder private var connected: some View {
        if let beat = model.heartbeat {
            Text("Das ist dein Puls, gerade jetzt.").font(.title.weight(.bold).width(.condensed))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(String(beat.rate)).font(.system(size: 76, weight: .heavy).width(.compressed)).monospacedDigit()
                Text("bpm").font(.title3.weight(.medium))
                BeatDot(isLive: true, beat: model.lastHeartbeat, size: 16)
            }
            .accessibilityElement(children: .combine)
            if model.receiving != nil {
                Text("Im Hintergrund kommen schon die Tage an, die dein Band gespeichert hat.").font(.subheadline).foregroundStyle(palette.secondary)
            }
        } else {
            message("Verbunden.", "Leg dein Band an, dann siehst du hier deinen Puls.")
        }
        Spacer(minLength: 12)
        Button("Das ist meins", action: done).buttonStyle(.prominent)
        Button("Anderes Band suchen") { model.forgetStrap(); model.search() }.font(.headline).frame(maxWidth: .infinity, minHeight: 48)
    }
}
