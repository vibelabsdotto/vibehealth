import SwiftUI

/// First contact: a promise, a quiet search, and then your own pulse on the horizon.
struct OnboardingView: View {
    let model: AppModel
    let host: Host
    private enum Step { case welcome, pairing, mood, server }
    @State private var step = Step.welcome
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            if step == .pairing, model.phase == .connected, let beat = model.heartbeat {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(String(beat.rate)).font(.number(132)).tracking(-7).monospacedDigit().contentTransition(.numericText(value: Double(beat.rate)))
                        .animation(.snappy, value: beat.rate)
                    Text("bpm").font(.title.weight(.bold)).foregroundStyle(Color.ink.opacity(0.8))
                }
                .padding(.vertical, -14).padding(.bottom, 12)
                .accessibilityElement(children: .combine)
                    .transition(.blurReplace)
            }
            Group {
                switch step {
                case .welcome: welcome
                case .pairing: PairingSteps(model: model, isInOnboarding: true) { step = .mood }
                case .mood: mood
                case .server: server
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 24).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .background { OpeningHorizon(stage: stage, beat: model.lastHeartbeat, ground: ground) }
        .animation(.easeInOut(duration: 0.4), value: step)
        .animation(.easeInOut(duration: 0.6), value: model.heartbeat == nil)
        .environment(\.level, hasPulse ? .lockedIn : .unknown)
        .foregroundStyle(Color.ink)
        .tint(Color.ink)
    }

    private var hasPulse: Bool { model.phase == .connected && model.lastHeartbeat != nil }
    private var stage: OpeningHorizon.Stage {
        switch step {
        case .welcome: .promise
        case .pairing: hasPulse ? .live : .searching
        case .mood, .server: hasPulse ? .live : .quiet
        }
    }

    private var ground: Double {
        switch step {
        case .welcome: 0.50
        case .pairing: hasPulse ? 0.385 : 0.50
        case .mood: 0.17
        case .server: 0.42
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("VibeHealth").font(.system(size: 44, weight: .heavy)).tracking(-1.5)
            Text("Dein WHOOP-Band, deine Daten. Erholung, Schlaf, Belastung und alle Biomarker, direkt vom Band auf dein iPhone.")
                .font(.title3).foregroundStyle(Color.ink.opacity(0.85))
            VStack(spacing: 4) {
                Button("Band verbinden") { step = .pairing; model.search() }.buttonStyle(.prominent)
                Button("Erst mal umsehen") { Task { await host.open(.sample) } }.font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .padding(.top, 24)
        }
        .transition(.opacity)
    }

    private var mood: some View {
        VStack(alignment: .leading, spacing: 12) {
            CreatureView(creature: .example).frame(maxWidth: .infinity).frame(height: 280).padding(.bottom, 8)
            Text("Jeder Tag wird ein Wesen").font(.title.weight(.bold))
            Text("Dein Körper gibt ihm Farbe und Form. Deine Stimmung und drei Dinge, für die du dankbar bist, wecken es auf. Ändern kannst du es jederzeit.").font(.body).foregroundStyle(Color.ink.opacity(0.85))
            VStack(spacing: 4) {
                Button("Journal führen") { finish(mood: true) }.buttonStyle(.prominent)
                Button("Nein, weglassen") { finish(mood: false) }.font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .padding(.top, 20)
        }
        .transition(.opacity)
    }

    private var server: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Deine Daten sichern?").font(.title.weight(.bold))
            Text("Mit Apple anmelden, dann liegt eine Kopie auf deinem Server. Ein neues iPhone hat alles wieder, und du kannst deine KI nach deinem Schlaf fragen.").font(.body).foregroundStyle(Color.ink.opacity(0.85))
            if let problem { Text(problem).font(.subheadline).foregroundStyle(Level.recharge.tint) }
            VStack(spacing: 4) {
                AppleSignIn(server: model.server, problem: $problem) { model.hasFinishedSetup = true }.frame(height: 54)
                Button("Nur auf diesem iPhone") { model.hasFinishedSetup = true }.font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .padding(.top, 20)
        }
        .transition(.opacity)
    }

    private func finish(mood: Bool) {
        model.isMoodEnabled = mood
        step = .server
    }
}

/// Pairing later on, from the settings.
struct PairingView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            PairingSteps(model: model) { dismiss() }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(Color.ink)
                .background(Color.paper)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Abbrechen", systemImage: "xmark") { model.stopSearching(); dismiss() } } }
        }
        .presentationDetents([.medium])
        .onAppear { model.search() }
    }
}

struct PairingSteps: View {
    let model: AppModel
    /// The big number above already shows the pulse.
    var isInOnboarding = false
    var done: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch model.phase {
            case .bluetoothOff:
                message("Bluetooth ist aus.", "Schalt es ein, dann geht's von allein weiter.")
            case .bluetoothDenied:
                message("VibeHealth darf Bluetooth nicht nutzen.", "Ohne Bluetooth erreicht die App dein Band nicht.")
                Color.clear.frame(height: 12)
                Button("Einstellungen öffnen") { openURL(URL(string: UIApplication.openSettingsURLString)!) }.buttonStyle(.prominent)
            case .unsupported:
                message("Dieses Gerät kann kein Bluetooth LE.", "Damit lässt sich kein Band verbinden.")
            case .notFound:
                message("Kein Band gefunden.", "Ist es geladen und in der Nähe? Eine andere App mit Zugriff auf dein Band muss geschlossen sein.")
                Color.clear.frame(height: 12)
                Button("Nochmal suchen", action: model.search).buttonStyle(.prominent)
            case let .shared(id, name):
                message("Dein Band hängt noch an einer anderen App.", "Schließ die WHOOP-App ganz, auch NOOP, falls du es nutzt. Dann verbinde \(name).")
                Color.clear.frame(height: 12)
                Button("Jetzt verbinden") { model.choose(id) }.buttonStyle(.prominent)
                Button("Nochmal suchen", action: model.search).font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            case let .found(id, name):
                message("Band gefunden.", "\(name)")
                Color.clear.frame(height: 12)
                Button("Verbinden") { model.choose(id) }.buttonStyle(.prominent)
            case .refused:
                message("Dein Band lässt mich noch nicht rein.", "Es ist an eine andere App gebunden. Schließ die WHOOP-App ganz und versuch es noch einmal.")
                Color.clear.frame(height: 12)
                Button("Nochmal versuchen", action: model.search).buttonStyle(.prominent)
            case .connecting, .away:
                message("Verbinde …", "Falls iOS nach der Kopplung fragt, tipp auf Koppeln.")
            case .connected: connected
            case .idle, .searching:
                message("Suche dein Band …", "Leg es an oder halt es ans iPhone.")
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.3), value: model.phase)
        .sensoryFeedback(.success, trigger: model.phase) { $1 == .connected }
    }

    private func message(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title.weight(.bold)).fixedSize(horizontal: false, vertical: true)
            Text(text).font(.body).foregroundStyle(Color.ink.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity)
    }

    @ViewBuilder private var connected: some View {
        if let beat = model.heartbeat {
            Text("Das ist dein Puls.").font(.title.weight(.bold))
            if !isInOnboarding {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(beat.rate)).font(.number(76)).tracking(-3).monospacedDigit()
                    Text("bpm").font(.title3.weight(.medium))
                    BeatDot(beat: model.lastHeartbeat, size: 16)
                }
                .accessibilityElement(children: .combine)
            }
            if model.receiving != nil {
                Text("Im Hintergrund kommen schon die Tage an, die dein Band gespeichert hat.").font(.subheadline).foregroundStyle(Color.ink.opacity(0.8))
            }
        } else {
            message("Verbunden.", "Leg dein Band an, dann siehst du hier deinen Puls.")
        }
        HStack {
            Text(model.strapName ?? "WHOOP 4.0").font(.body.weight(.medium)).lineLimit(1)
            Spacer(minLength: 12)
            Button("Vibrieren lassen", systemImage: "iphone.radiowaves.left.and.right", action: model.buzz).labelStyle(.titleOnly)
                .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 40).background(Color.white.opacity(0.14), in: .capsule).contentShape(Capsule())
        }
        .padding(.vertical, 6)
        Button("Das ist meins", action: done).buttonStyle(.prominent)
        Button("Anderes Band suchen") { model.forgetStrap(); model.search() }.font(.headline).frame(maxWidth: .infinity, minHeight: 50)
    }
}
