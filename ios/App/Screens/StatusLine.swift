import SwiftUI

/// Speaks up only when something needs attention or is under way.
struct StatusLine: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let notice {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: notice.symbol).font(.subheadline.weight(.medium)).foregroundStyle(Color.ink)
                Text(notice.text).font(.subheadline).foregroundStyle(Color.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let action = notice.action {
                    Button(action.title, action: action.run).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
            .background(Color.card, in: .rect(cornerRadius: 16))
            .transition(.opacity)
            .animation(.default, value: notice.text)
        }
    }

    struct Notice {
        var symbol: String
        var text: String
        var action: (title: LocalizedStringKey, run: () -> Void)?
    }

    private var notice: Notice? {
        guard model.strapName != nil else { return nil }
        switch model.phase {
        case .bluetoothOff:
            return Notice(symbol: "antenna.radiowaves.left.and.right.slash",
                          text: String(localized: "Bluetooth ist aus. Schalt es ein, dann geht's von allein weiter."))
        case .bluetoothDenied:
            return Notice(symbol: "hand.raised", text: String(localized: "VibeHealth darf Bluetooth nicht nutzen."),
                          action: ("Einstellungen", { openURL(URL(string: UIApplication.openSettingsURLString)!) }))
        case .refused:
            return Notice(symbol: "link", text: String(localized: "Dein Band hängt noch an einer anderen App. Schließ die WHOOP-App ganz, dann geht's weiter."))
        case .away:
            guard model.source == .strap else { return nil }
            guard let last = model.lastSync else { return Notice(symbol: "wave.3.right", text: String(localized: "Dein Band ist nicht in der Nähe.")) }
            // Being away for a while is normal. Only old data deserves a word.
            guard Date.now.timeIntervalSince(last) > 3600 else { return nil }
            return Notice(symbol: "wave.3.right", text: String(localized: "Band nicht in der Nähe. Letzte Messung \(Self.moment(last))."))
        case .connected:
            if let receiving = model.receiving, Date.now.timeIntervalSince(receiving.from) > 5400 {
                return Notice(symbol: "arrow.down", text: String(localized: "Deine Daten werden geladen, bis \(Self.moment(receiving.reached)) sind sie da."))
            }
            if !model.isWorn { return Notice(symbol: "applewatch.slash", text: String(localized: "Du trägst dein Band gerade nicht.")) }
            if model.syncProblem != nil {
                return Notice(symbol: "exclamationmark.arrow.circlepath", text: String(localized: "Die Übertragung ist abgebrochen. Nichts ging verloren."),
                              action: ("Nochmal", model.sync))
            }
            if let battery = model.battery, battery < 15, !model.isCharging {
                return Notice(symbol: "battery.25percent", text: String(localized: "Dein Band hat noch \(Int(battery)) % Akku."))
            }
            return nil
        default: return nil
        }
    }

    static func moment(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return String(localized: "heute um \(time)") }
        if Calendar.current.isDateInYesterday(date) { return String(localized: "gestern um \(time)") }
        return String(localized: "am \(date.formatted(.dateTime.day().month(.abbreviated))) um \(time)")
    }
}
