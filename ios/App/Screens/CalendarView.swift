import SwiftUI

/// Months of small weather tiles.
struct CalendarView: View {
    let model: AppModel
    var selected: DayKey
    var choose: (DayKey) -> Void
    @State private var month: Date?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, selected: DayKey, choose: @escaping (DayKey) -> Void) {
        self.model = model
        self.selected = selected
        self.choose = choose
        _month = State(initialValue: Calendar.current.dateInterval(of: .month, for: selected.date)?.start)
    }

    var body: some View {
        let palette = Palette[Weather(score: model.day(model.currentKey).score)]
        let months = months
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(months, id: \.self) { month in
                        MonthGrid(model: model, month: month, selected: selected) { key in
                            choose(key)
                            dismiss()
                        }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, Layout.margin)
                .padding(.bottom, 24)
            }
            .scrollPosition(id: $month, anchor: .center)
            .background(palette.ground)
            .navigationTitle("Kalender")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Heute") { choose(model.currentKey); dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig", systemImage: "xmark") { dismiss() } }
            }
        }
        .environment(\.palette, palette)
        .tint(palette.accent)
        .presentationDetents([.medium, .large])
    }

    private var months: [Date] {
        let calendar = Calendar.current
        let first = model.knownKeys.first?.date ?? .now
        var month = calendar.dateInterval(of: .month, for: first)!.start
        var result: [Date] = []
        while month <= .now {
            result.append(month)
            month = calendar.date(byAdding: .month, value: 1, to: month)!
        }
        return result
    }
}

private struct MonthGrid: View {
    let model: AppModel
    var month: Date
    var selected: DayKey
    var choose: (DayKey) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: month)!.count
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let first = DayKey(month)
        VStack(alignment: .leading, spacing: 8) {
            Text(month.formatted(.dateTime.month(.wide).year())).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<lead, id: \.self) { index in Color.clear.frame(height: 1).id("lead\(index)") }
                ForEach(0..<count, id: \.self) { index in tile(first.advanced(by: index), number: index + 1) }
            }
        }
    }

    @ViewBuilder private func tile(_ key: DayKey, number: Int) -> some View {
        let day = model.day(key), colors = Palette[Weather(score: day.score)]
        let isKnown = !day.isEmpty, isFuture = key > model.currentKey
        Button { choose(key) } label: {
            Text(String(number))
                .font(.subheadline.weight(isKnown ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(isKnown ? colors.text : palette.secondary.opacity(isFuture ? 0.35 : 0.8))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(isKnown ? AnyShapeStyle(colors.middle) : AnyShapeStyle(palette.text.opacity(isFuture ? 0 : 0.05)), in: .rect(cornerRadius: 9))
                .overlay { if key == selected { RoundedRectangle(cornerRadius: 9).stroke(palette.text, lineWidth: 2) } }
        }
        .buttonStyle(.quiet)
        .disabled(isFuture)
        .accessibilityLabel("\(key.date.formatted(date: .long, time: .omitted))\(day.score.map { ", Vibe Check \($0)" } ?? "")")
    }
}
