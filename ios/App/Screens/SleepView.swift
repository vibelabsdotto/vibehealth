import SwiftUI

struct SleepView: View {
    let model: AppModel
    let key: DayKey
    @State private var selected: Date?
    @State private var isEditing = false

    var body: some View {
        let day = model.day(key)
        DetailPage(title: "Schlaf") {
            if let night = day.night {
                Figure(value: day.sleepPerformance.map { Words.number($0) } ?? Words.clock(night.minutesAsleep), unit: day.sleepPerformance == nil ? "h" : "%",
                       line: day.sleepNeed.map { String(localized: "\(Words.duration(night.minutesAsleep)) geschlafen, \(Words.duration($0.total)) gebraucht") } ?? String(localized: "geschlafen"),
                       rating: model.rating(day.sleepPerformance == nil ? .sleep : .performance, key))
            } else {
                Figure(line: String(localized: "Für diese Nacht gibt es keine Schlafdaten."))
            }
        } content: {
            if let night = day.night {
                ComparisonCard(model: model, metric: day.sleepPerformance == nil ? .sleep : .performance, key: key)
                phases(night, isEdited: day.sleepEdit != nil, canEdit: day.origin == .strap)
                if let naps = day.naps { napped(naps) }
                if key == model.currentKey, let tonight = model.tonight { ahead(tonight) }
                if let need = day.sleepNeed { needed(need, night) }
                SectionTitle("Qualität")
                Card {
                    Rows {
                        ForEach([Metric.efficiency, .consistency, .disturbances, .respiration]) { metric in
                            NavigationLink(value: Navigator.Detail.metric(metric)) { ValueLine(model: model, metric: metric, key: key) }.buttonStyle(.quiet)
                        }
                    }
                }
            }
            if day.night == nil, day.origin == .strap {
                Card {
                    Button { isEditing = true } label: {
                        Label("Schlafzeiten eintragen", systemImage: "pencil").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.quiet)
                }
            }
            SectionTitle("Verlauf")
            Card { TrendChart(model: model, metric: .sleep, end: key, period: .month) }
        }
        .sheet(isPresented: $isEditing) { SleepEditor(model: model, key: key) }
    }

    private func napped(_ naps: [Nap]) -> some View {
        Group {
            SectionTitle("Nickerchen")
            Card {
                Rows {
                    ForEach(naps) { nap in
                        FactRow(title: "\(nap.start.formatted(date: .omitted, time: .shortened)) – \(nap.end.formatted(date: .omitted, time: .shortened))", value: Words.clock(nap.minutes), unit: "h")
                    }
                }
                Text("Was du am Tag nachholst, fehlt dir heute Nacht nicht mehr.").font(.footnote).foregroundStyle(Color.muted).padding(.top, 6)
            }
        }
    }

    private func ahead(_ tonight: SleepPlan.Tonight) -> some View {
        Group {
            SectionTitle("Heute Nacht")
            Card {
                Rows {
                    FactRow(title: "Schlafbedarf", value: Words.clock(tonight.need), unit: "h")
                    FactRow(title: "Licht aus", value: tonight.lightsOut > .now ? tonight.lightsOut.formatted(date: .omitted, time: .shortened) : String(localized: "Jetzt"))
                    FactRow(title: "Aufwachen wie sonst", value: tonight.wake.formatted(date: .omitted, time: .shortened))
                }
            }
        }
    }

    private func phases(_ night: Night, isEdited: Bool, canEdit: Bool) -> some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                Text(selected == nil ? "Schlafphasen" : "Um \(selected!.formatted(date: .omitted, time: .shortened))").font(.headline).monospacedDigit()
                Spacer()
                if let selected, let stage = night.spans.first(where: { selected >= $0.start && selected < $0.end })?.stage {
                    Text(stage.name).font(.subheadline.weight(.medium))
                } else if night.spans.isEmpty {
                    Text(night.times).font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                }
                if canEdit, selected == nil {
                    Button { isEditing = true } label: {
                        Label(isEdited ? "Angepasst" : "Anpassen", systemImage: "pencil").font(.subheadline.weight(.medium)).labelIconToTitleSpacing(5)
                            .foregroundStyle(Color.muted).padding(.vertical, 12).padding(.leading, 12).contentShape(Rectangle())
                    }
                    .buttonStyle(.quiet).padding(.vertical, -12)
                    .accessibilityLabel("Schlafzeiten anpassen").accessibilityValue(isEdited ? Text("Angepasst") : Text(verbatim: ""))
                }
            }
            if !night.spans.isEmpty { NightGraph(night: night, selected: $selected).padding(.top, 14).padding(.bottom, 12) }
            if night.spans.isEmpty, night.hasStages { StageBar(night: night, height: 26).padding(.top, 14).padding(.bottom, 4) }
            if night.hasStages {
                let total = Stage.allCases.reduce(0) { $0 + night.minutes(in: $1) }
                Rows {
                    ForEach([Stage.deep, .rem, .light, .awake], id: \.self) { stage in stageRow(stage, night, share: night.minutes(in: stage) / max(total, 1)) }
                }
                .padding(.top, night.spans.isEmpty ? 6 : 0)
                Text("Erholsamer Schlaf (Tief und REM): \(Words.duration(night.restorative))").font(.footnote).foregroundStyle(Color.muted).padding(.top, 6)
            } else {
                Text(isEdited ? "Für diese Zeiten hat dein Band zu wenig gemessen, um Phasen zu erkennen." : "Für diese Nacht kennt das Band nur Bewegung. Phasen lassen sich daraus nicht ablesen.")
                    .font(.footnote).foregroundStyle(Color.muted).padding(.top, 8)
            }
        }
    }

    private func stageRow(_ stage: Stage, _ night: Night, share: Double) -> some View {
        let metric: Metric? = stage == .deep ? .deep : stage == .rem ? .rem : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(stage.tint).frame(width: 9, height: 9)
                Text(stage.name).font(.body)
                Text("\(Int((share * 100).rounded())) %").font(.rowNumber)
                Spacer()
                Text(Words.duration(night.minutes(in: stage))).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Color.muted)
            }
            Meter(value: share, tint: stage.tint)
            if let metric, let rating = model.rating(metric, key) { RatingLabel(rating: rating, metric: metric, hasRange: true) }
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private func needed(_ need: SleepNeed, _ night: Night) -> some View {
        Group {
            SectionTitle("Schlafbedarf")
            Card {
                Rows {
                    FactRow(title: "Grundbedarf", value: Words.clock(need.base), unit: "h")
                    if need.debt >= 1 { FactRow(title: "Schlafschuld", value: "+\(Words.clock(need.debt))", unit: "h") }
                    if need.strain >= 1 { FactRow(title: "Belastung vom Vortag", value: "+\(Words.clock(need.strain))", unit: "h") }
                    FactRow(title: "Gebraucht", value: Words.clock(need.total), unit: "h")
                    FactRow(title: "Bekommen", value: Words.clock(night.minutesAsleep), unit: "h")
                }
            }
        }
    }
}
