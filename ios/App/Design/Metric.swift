import SwiftUI

/// Everything that is tracked, with its words and its way of being drawn.
nonisolated enum Metric: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recovery, hrv, resting, average, peak, stress, vo2max
    case respiration, spo2, skin
    case sleep, performance, deep, rem, efficiency, consistency, disturbances, debt
    case strain, energy, steps

    var id: Self { self }

    var title: String {
        switch self {
        case .recovery: String(localized: "Erholung")
        case .hrv: String(localized: "HRV")
        case .resting: String(localized: "Ruhepuls")
        case .average: String(localized: "Durchschnittspuls")
        case .peak: String(localized: "Höchster Puls")
        case .stress: String(localized: "Stress")
        case .vo2max: String(localized: "VO₂max")
        case .respiration: String(localized: "Atemfrequenz")
        case .spo2: String(localized: "Blutsauerstoff")
        case .skin: String(localized: "Hauttemperatur")
        case .sleep: String(localized: "Schlafdauer")
        case .performance: String(localized: "Schlafleistung")
        case .deep: String(localized: "Tiefschlaf")
        case .rem: String(localized: "REM-Schlaf")
        case .efficiency: String(localized: "Schlafeffizienz")
        case .consistency: String(localized: "Schlafkonsistenz")
        case .disturbances: String(localized: "Wachphasen")
        case .debt: String(localized: "Schlafschuld")
        case .strain: String(localized: "Belastung")
        case .energy: String(localized: "Kalorien")
        case .steps: String(localized: "Schritte")
        }
    }

    var unit: String? {
        switch self {
        case .recovery, .spo2, .performance, .efficiency, .consistency: "%"
        case .hrv: "ms"
        case .resting, .average, .peak: "bpm"
        case .respiration: String(localized: "/min")
        case .skin: "°C"
        case .sleep, .deep, .rem, .debt: "h"
        case .energy: "kcal"
        case .stress, .vo2max, .disturbances, .strain, .steps: nil
        }
    }

    func value(_ day: Day, body: DayBuilder.Body = .init()) -> Double? {
        switch self {
        case .recovery: day.score.map(Double.init)
        case .hrv: day.hrv
        case .resting: day.restingRate
        case .average: day.averageRate
        case .peak: day.peakRate.map(Double.init)
        case .stress: day.stress
        // Heart-rate ratio method (Uth et al., 2004). Without a known maximum it would be a guess.
        case .vo2max: body.isMaximumKnown ? day.restingRate.map { 15.3 * body.maximumRate / $0 } : nil
        case .respiration: day.respiration
        case .spo2: day.spo2
        case .skin: day.skinDeviation
        case .sleep: day.night?.minutesAsleep
        case .performance: day.sleepPerformance
        case .deep: day.night.flatMap { $0.hasStages ? $0.minutes(in: .deep) : nil }
        case .rem: day.night.flatMap { $0.hasStages ? $0.minutes(in: .rem) : nil }
        case .efficiency: day.night.map { $0.efficiency * 100 }
        case .consistency: day.consistency
        case .disturbances: day.night.map { Double($0.disturbances) }
        case .debt: day.sleepNeed?.debt
        case .strain: day.strain
        case .energy: day.energy
        case .steps: day.steps.map(Double.init)
        }
    }

    func text(_ value: Double) -> String {
        switch self {
        case .sleep, .deep, .rem, .debt: Words.clock(value)
        case .respiration, .strain, .stress: Words.number(value, digits: 1)
        case .skin: value.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false))).replacingOccurrences(of: "-", with: "−")
        default: Words.number(value)
        }
    }

    /// Sums and scores stand on zero, everything else is read around its usual value.
    var isBar: Bool {
        switch self {
        case .recovery, .strain, .steps, .energy, .sleep, .performance, .deep, .rem, .debt, .disturbances: true
        default: false
        }
    }

    var ceiling: Double? {
        switch self {
        case .recovery, .performance: 100
        case .strain: 21
        default: nil
        }
    }

    var explanation: String {
        switch self {
        case .recovery: String(localized: "Wie bereit dein Körper für Belastung ist. Verglichen werden HRV, Ruhepuls und Schlaf der letzten Nacht mit deinen letzten 30 Nächten. Ab 67 % ist sie grün, ab 34 % gelb, darunter rot.")
        case .hrv: String(localized: "Herzratenvariabilität: wie stark der Abstand zwischen zwei Herzschlägen schwankt, gemessen im Schlaf als RMSSD. Höher als üblich heißt meist gut erholt. Wichtig ist dein eigener Verlauf, nicht der Vergleich mit anderen.")
        case .resting: String(localized: "Der niedrigste Fünf-Minuten-Schnitt deines Pulses im Schlaf. Alkohol, spätes Essen, Stress oder ein Infekt treiben ihn hoch.")
        case .average: String(localized: "Der mittlere Puls über den ganzen Tag, Schlaf eingeschlossen.")
        case .peak: String(localized: "Der höchste Puls des Tages.")
        case .stress: String(localized: "Von 0 bis 3: wie weit dein Puls im Wachen über deinem Ruhepuls liegt. Unter 1 ist niedrig, ab 2 hoch. Sport und zügiges Gehen siehst du grau. Sie zählen nicht mit, weil dein Puls da vom Bewegen steigt. Koffein, Hitze und Aufregung siehst du hier ebenfalls.")
        case .vo2max: String(localized: "Geschätzt aus dem Verhältnis von Maximalpuls und Ruhepuls. Ein Labortest ist deutlich genauer, der Trend taugt trotzdem.")
        case .respiration: String(localized: "Atemzüge pro Minute im Schlaf, abgelesen am Rhythmus deiner Herzschläge. Sie schwankt kaum. Ein Sprung nach oben kommt oft vor einer Erkältung.")
        case .spo2: String(localized: "Sauerstoffsättigung im Schlaf. Dein Band misst sie nachts etwa alle 20 Minuten, die App nimmt den Schnitt. Das Feld dafür ist erst vor Kurzem entschlüsselt worden, der Wert kann also noch danebenliegen. Tage aus deinem WHOOP-Konto zeigen den Wert von WHOOP.")
        case .skin: String(localized: "Abweichung von deiner üblichen Hauttemperatur im Schlaf. Direkt vom Band ist sie ein Näherungswert.")
        case .sleep: String(localized: "Die Zeit, die du wirklich geschlafen hast, ohne Wachphasen.")
        case .performance: String(localized: "Wie viel von dem Schlaf, den du gebraucht hättest, du bekommen hast.")
        case .deep: String(localized: "In dieser Phase erholt sich vor allem dein Körper. Die Phasen sind aus Puls und Bewegung geschätzt.")
        case .rem: String(localized: "In dieser Phase verarbeitet dein Kopf den Tag. Die Phasen sind aus Puls und Bewegung geschätzt.")
        case .efficiency: String(localized: "Anteil der Zeit im Bett, in der du geschlafen hast.")
        case .consistency: String(localized: "Wie ähnlich deine Einschlaf- und Aufwachzeiten den letzten vier Nächten sind.")
        case .disturbances: String(localized: "Wie oft du nachts wach warst. Ein paar kurze Wachphasen sind normal.")
        case .debt: String(localized: "Fehlender Schlaf der Nacht davor, der deinen Bedarf erhöht.")
        case .strain: String(localized: "Von 0 bis 21: wie stark Herz und Kreislauf über den Tag gefordert waren. Die Skala ist logarithmisch, die letzten Punkte sind die schwersten.")
        case .energy: String(localized: "Gesamtverbrauch des Tages aus Grundumsatz und Puls. Dafür braucht die App Gewicht, Größe, Alter und Geschlecht.")
        case .steps: String(localized: "Dein Band zählt mit und liegt dabei meist etwas zu hoch, darum rechnet die App rund ein Sechstel herunter. Hat dein iPhone mehr gezählt, gilt das iPhone.")
        }
    }

    /// Why there is no number, in a few words.
    @MainActor func missing(_ day: Day, model: AppModel) -> String {
        switch self {
        case .spo2: String(localized: "Kommt mit der nächsten Nacht")
        case .energy where model.body.weight == nil || model.body.height == nil || model.body.birthYear == nil || model.body.sex == nil: String(localized: "Körperdaten fehlen")
        case .vo2max where !model.body.isMaximumKnown: String(localized: "Maximalpuls fehlt")
        case .steps: String(localized: "Tippen, um das iPhone zählen zu lassen")
        case .skin where day.skinRaw != nil || day.skinTemperature != nil, .consistency where day.night != nil: String(localized: "Braucht noch ein paar Nächte")
        case .recovery where day.night != nil: String(localized: "Braucht noch ein paar Nächte")
        case .average, .peak, .stress, .strain, .energy: String(localized: "Noch keine Messung")
        default: String(localized: "Keine Schlafdaten")
        }
    }
}

extension AppModel {
    func value(_ metric: Metric, _ key: DayKey) -> Double? { metric.value(day(key), body: body) }
    func values(_ metric: Metric, through key: DayKey, count: Int) -> [Double?] {
        (0..<count).reversed().map { value(metric, key.advanced(by: -$0)) }
    }

    /// Middle two thirds of the last 30 days before `key`.
    func usual(_ metric: Metric, before key: DayKey) -> ClosedRange<Double>? {
        let past = (1...30).compactMap { value(metric, key.advanced(by: -$0)) }
        guard past.count >= 7, let low = Statistics.percentile(past, 0.16), let high = Statistics.percentile(past, 0.84), high > low else { return nil }
        return low...high
    }
}
