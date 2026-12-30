import SwiftUI

/// Puts right when you fell asleep and woke up. Everything that follows from the night is worked out again.
struct SleepEditor: View {
    let model: AppModel
    let key: DayKey
    @Environment(\.dismiss) private var dismiss
    @State private var asleep: Date
    @State private var awake: Date
    @State private var height: CGFloat = 460

    init(model: AppModel, key: DayKey) {
        self.model = model
        self.key = key
        let night = model.day(key).night
        _asleep = State(initialValue: night?.start ?? key.date.addingTimeInterval(-3600))
        _awake = State(initialValue: night?.end ?? key.date.addingTimeInterval(7 * 3600))
    }

    private var times: Range<Date> { SleepEdit.dates(on: key, asleep: asleep, awake: awake) }
    private var minutes: Double { times.upperBound.timeIntervalSince(times.lowerBound) / 60 }

    /// Why these times cannot be.
    private var objection: LocalizedStringKey? {
        if !SleepEdit.length.contains(minutes) { return "Eine Nacht dauert hier zwischen 30 Minuten und 16 Stunden." }
        if times.upperBound > .now { return "So spät ist es noch nicht." }
        if let before = model.day(key.advanced(by: -1)).night, before.end > times.lowerBound { return "Da hast du noch die Nacht davor geschlafen." }
        if let after = model.day(key.advanced(by: 1)).night, after.start < times.upperBound { return "Da beginnt schon die nächste Nacht." }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Wann hast du geschlafen?").font(.title2.weight(.bold))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Words.clock(minutes)).font(.number(56)).tracking(-2).contentTransition(.numericText())
                Text("h").font(.title3.weight(.semibold)).foregroundStyle(Color.ink.opacity(0.75))
            }
            .animation(.snappy(duration: 0.25), value: minutes)
            .accessibilityElement(children: .combine)
            .padding(.top, 14)
            VStack(spacing: 0) {
                DatePicker("Eingeschlafen", selection: $asleep, displayedComponents: .hourAndMinute).frame(minHeight: 56)
                Hairline()
                DatePicker("Aufgewacht", selection: $awake, displayedComponents: .hourAndMinute).frame(minHeight: 56)
            }
            .font(.body).padding(.horizontal, 16)
            .background(Color.card, in: .rect(cornerRadius: 16))
            .padding(.top, 12)
            Text(objection ?? "Phasen, HRV, Ruhepuls, Erholung und Belastung werden neu berechnet. Wachphasen dazwischen erkennt weiter dein Band.")
                .font(.footnote).foregroundStyle(objection == nil ? Color.muted : Color.ink)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 12)
            VStack(spacing: 10) {
                Button("Sichern") { model.setSleep(times, on: key); dismiss() }.buttonStyle(.prominent).disabled(objection != nil)
                if model.day(key).sleepEdit != nil {
                    Button { model.setSleep(nil, on: key); dismiss() } label: {
                        Text("Wieder automatisch erkennen").font(.headline).frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(.quiet)
                }
            }
            .padding(.top, 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 8)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.sheet)
    }
}
