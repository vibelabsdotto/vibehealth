import SwiftUI

enum BatterySymbol {
    static func name(_ percent: Double) -> String {
        switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

/// Speaks up only when something needs attention or is under way.
struct StatusLine: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let notice {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: notice.symbol).font(.body.weight(.semibold)).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(notice.title).font(.subheadline.weight(.semibold))
                        if let text = notice.text { Text(text).font(.footnote).monospacedDigit().foregroundStyle(Color.muted) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let action = notice.action {
                        Button(action: action.run) {
                            Text(action.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.paper).padding(.horizontal, 14).frame(minHeight: 36)
                                .background(Color.ink, in: .capsule).padding(.vertical, 4).contentShape(Rectangle())
                        }
                        .buttonStyle(.quiet)
                    }
                }
                if let progress = notice.progress { Meter(value: progress, height: 3).animation(.easeOut(duration: 0.6), value: progress) }
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 48)
            .background(Color.card, in: .rect(cornerRadius: 16))
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        }
    }

    struct Notice {
        var symbol: String
        var title: String
        var text: String?
        var progress: Double?
        var action: (title: LocalizedStringKey, run: () -> Void)?
    }

    private var notice: Notice? {
        guard model.strapName != nil else { return nil }
        let last = model.lastSync.map { String(localized: "Letzte Messung \(Self.moment($0))") }
        switch model.phase {
        case .bluetoothOff:
            return Notice(symbol: "antenna.radiowaves.left.and.right.slash", title: String(localized: "Bluetooth ist aus"),
                          text: last ?? String(localized: "Schalt es ein, dann geht's von allein weiter."))
        case .bluetoothDenied:
            return Notice(symbol: "hand.raised.fill", title: String(localized: "Bluetooth ist gesperrt"),
                          text: last ?? String(localized: "Ohne kommt nichts an."),
                          action: ("Erlauben", { openURL(URL(string: UIApplication.openSettingsURLString)!) }))
        case .refused:
            return Notice(symbol: "link", title: String(localized: "Dein Band hängt an einer anderen App"), text: String(localized: "Schließ die WHOOP-App ganz, dann geht's weiter."))
        case .away:
            guard model.source == .strap else { return nil }
            // Being away for a while is normal. Only old data deserves a word.
            guard Date.now.timeIntervalSince(model.lastSync ?? .distantPast) > 3600 else { return nil }
            return Notice(symbol: "wave.3.right", title: String(localized: "Dein Band ist nicht in der Nähe"), text: last)
        case .connected:
            if let receiving = model.receiving, Date.now.timeIntervalSince(receiving.from) > 5400 {
                return Notice(symbol: "arrow.down", title: String(localized: "Dein Band überträgt"), text: String(localized: "Angekommen bis \(Self.moment(receiving.reached))"),
                              progress: model.receivingProgress)
            }
            if !model.isWorn { return Notice(symbol: "applewatch.slash", title: String(localized: "Du trägst dein Band gerade nicht"), text: last) }
            if model.syncProblem != nil {
                return Notice(symbol: "exclamationmark.arrow.circlepath", title: String(localized: "Übertragung abgebrochen"), text: String(localized: "Nichts ging verloren."),
                              action: ("Nochmal", model.sync))
            }
            if let battery = model.battery, battery < 15, !model.isCharging {
                return Notice(symbol: BatterySymbol.name(battery), title: String(localized: "Dein Band hat noch \(Int(battery)) % Akku"))
            }
            return nil
        default: return nil
        }
    }

    static func moment(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return String(localized: "heute um \(time)") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "gestern um \(time)") }
        return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
    }
}
