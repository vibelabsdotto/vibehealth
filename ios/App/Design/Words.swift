import Foundation

/// Says what the numbers mean. Every sentence gives one reason that can be checked on the next screen.
enum Words {
    static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total < 60 ? String(localized: "\(total) min") : String(localized: "\(total / 60) h \(total % 60) min")
    }

    /// `7:42` for large type.
    static func clock(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func number(_ value: Double, digits: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    static func today(_ day: Day, hasStrap: Bool) -> String {
        guard let score = day.score else { return missing(day, hasStrap: hasStrap) }
        let verdict: String = switch Weather(score: score) {
        case .clear: String(localized: "Klare Sicht, du hast Reserven.")
        case .haze: String(localized: "Etwas Dunst, teil dir den Tag ein.")
        default: String(localized: "Heute lieber ruhig machen.")
        }
        // The reason has to point the same way as the verdict.
        let fitting = day.factors.filter { score >= 67 ? $0.effect > 0 : score < 34 ? $0.effect < 0 : true }
        guard let factor = (fitting.isEmpty ? day.factors : fitting).first else { return verdict }
        return verdict + " " + reason(factor)
    }

    static func missing(_ day: Day, hasStrap: Bool) -> String {
        if day.night != nil, day.baselineNights < VibeCheck.nightsNeeded {
            let left = VibeCheck.nightsNeeded - day.baselineNights
            return left == 1 ? String(localized: "Noch eine Nacht bis zu deinem ersten Vibe Check.")
                : String(localized: "Noch \(left) Nächte bis zu deinem ersten Vibe Check.")
        }
        if day.night == nil, !day.curve.isEmpty { return String(localized: "Für letzte Nacht fehlen Schlafdaten.") }
        return hasStrap ? String(localized: "Noch ist hier Nebel. Sobald dein Band Daten schickt, wird es klar.")
            : String(localized: "Noch ist hier Nebel. Verbinde dein WHOOP-Band, dann wird daraus dein Tag.")
    }

    static func reason(_ factor: Factor) -> String {
        let middle = (factor.usual.lowerBound + factor.usual.upperBound) / 2
        switch factor.kind {
        case .hrv:
            let percent = Int(((factor.value / middle - 1) * 100).rounded())
            if abs(percent) < 3 { return String(localized: "Deine HRV liegt genau in deinem Schnitt.") }
            return percent > 0 ? String(localized: "Deine HRV liegt \(percent) % über deinem Schnitt.")
                : String(localized: "Deine HRV liegt \(-percent) % unter deinem Schnitt.")
        case .restingRate:
            let beats = Int((factor.value - middle).rounded())
            if beats == 0 { return String(localized: "Dein Ruhepuls ist wie immer.") }
            if abs(beats) == 1 {
                return beats > 0 ? String(localized: "Dein Ruhepuls liegt einen Schlag über deinem Schnitt.")
                    : String(localized: "Dein Ruhepuls liegt einen Schlag unter deinem Schnitt.")
            }
            return beats > 0 ? String(localized: "Dein Ruhepuls liegt \(beats) Schläge über deinem Schnitt.")
                : String(localized: "Dein Ruhepuls liegt \(-beats) Schläge unter deinem Schnitt.")
        case .sleep:
            let missing = middle - factor.value
            if missing > 20 { return String(localized: "Dir fehlen \(duration(missing)) Schlaf.") }
            return String(localized: "Du hast \(duration(factor.value)) geschlafen.")
        }
    }

    /// WHOOP names activities in English, for example `weightlifting_msk`.
    static func sport(_ name: String) -> String {
        switch name.lowercased() {
        case "activity": String(localized: "Aktivität")
        case "commuting": String(localized: "Unterwegs")
        case "walking": String(localized: "Spaziergang")
        case "running": String(localized: "Laufen")
        case "cycling": String(localized: "Radfahren")
        case "mountain-biking": String(localized: "Mountainbike")
        case "swimming": String(localized: "Schwimmen")
        case "hiking-rucking": String(localized: "Wandern")
        case let name where name.hasPrefix("weightlifting"): String(localized: "Krafttraining")
        case "hiit": "HIIT"
        case "increase_relaxation", "meditation": String(localized: "Entspannung")
        default: name.replacing(/[-_]/, with: " ").capitalized
        }
    }

    static func strain(_ value: Double) -> String {
        switch value {
        case ..<6: String(localized: "Leicht")
        case ..<11: String(localized: "Moderat")
        case ..<16: String(localized: "Hoch")
        default: String(localized: "Sehr hoch")
        }
    }
}
