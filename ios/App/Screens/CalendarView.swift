import SwiftUI

/// Every day in the colour of its recovery.
struct CalendarView: View {
    let model: AppModel
    var selected: DayKey
    var choose: (DayKey) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Layout.gap) {
                        ForEach(Self.months(model), id: \.self) { month in
                            Card { MonthGrid(model: model, month: month, selected: selected) { choose($0); dismiss() } }.id(month)
                        }
                    }
                    .padding(.horizontal, Layout.margin)
                    .padding(.bottom, 24)
                }
                .defaultScrollAnchor(.bottom)
                .onAppear {
                    if let month = Calendar.current.dateInterval(of: .month, for: selected.date)?.start { reader.scrollTo(month, anchor: .center) }
                }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Kalender")
            .subtitle(isSample: model.source == .sample)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Heute") { choose(model.currentKey); dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig", systemImage: "xmark") { dismiss() } }
            }
            .tint(Color.ink)
        }
        .presentationDetents([.fraction(0.72), .large])
    }

    static func months(_ model: AppModel) -> [Date] {
        let calendar = Calendar.current
        var month = calendar.dateInterval(of: .month, for: model.knownKeys.first?.date ?? .now)!.start
        var result: [Date] = []
        while month <= .now {
            result.append(month)
            month = calendar.date(byAdding: .month, value: 1, to: month)!
        }
        return result
    }
}

struct MonthGrid: View {
    let model: AppModel
    var month: Date
    var selected: DayKey?
    var choose: (DayKey) -> Void

    var body: some View {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let first = DayKey(month)
        let scores = (0..<count).compactMap { model.day(first.advanced(by: $0)).score }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
                Spacer()
                if let mean = Statistics.mean(scores.map(Double.init)) {
                    Text("Ø \(Int(mean.rounded())) %").font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach((0..<7).map { "weekday\($0)" }, id: \.self) { id in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(Int(String(id.last!))! + calendar.firstWeekday - 1) % 7]).font(.label).foregroundStyle(Color.muted)
                        .accessibilityHidden(true)
                }
                ForEach((0..<lead).map { "lead\($0)" }, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach((0..<count).map { first.advanced(by: $0) }, id: \.self) { key in tile(key, number: calendar.component(.day, from: key.date)) }
            }
        }
    }

    @ViewBuilder private func tile(_ key: DayKey, number: Int) -> some View {
        let day = model.day(key), isFuture = key > model.currentKey, tint = Level(day.score).tint
        Button { choose(key) } label: {
            Text(String(number))
                .font(.subheadline.weight(day.score == nil ? .regular : .semibold)).monospacedDigit()
                .foregroundStyle(day.score != nil ? Color.paper : isFuture ? Color.faint.opacity(0.6) : .muted)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background {
                    if let score = day.score {
                        // The better the day within its colour, the brighter the tile.
                        RoundedRectangle(cornerRadius: 10).fill(tint.opacity(Self.strength(score)))
                    } else {
                        RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(isFuture ? 0 : 0.05))
                    }
                }
                .overlay { if key == selected { RoundedRectangle(cornerRadius: 12).stroke(Color.ink, lineWidth: 2).padding(-3) } }
        }
        .buttonStyle(.quiet)
        .disabled(isFuture)
        .accessibilityLabel("\(key.date.formatted(date: .long, time: .omitted))\(day.score.map { ", " + Metric.recovery.full(Double($0)) } ?? "")")
    }

    private static func strength(_ score: Int) -> Double {
        switch score {
        case 67...: 0.62 + 0.38 * Double(score - 67) / 33
        case 34...: 0.68 + 0.32 * Double(score - 34) / 32
        default: 0.72 + 0.28 * Double(33 - score) / 33
        }
    }
}
