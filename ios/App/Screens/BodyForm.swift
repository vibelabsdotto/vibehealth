import SwiftUI

/// What the formulas need to know about you. Stays on this iPhone.
struct BodyForm: View {
    @Bindable var model: AppModel
    @FocusState private var isTyping: Bool

    var body: some View {
        let year = Calendar.current.component(.year, from: .now)
        Form {
            Section {
                Stepper(value: maximum, in: 150...220, step: 1) { LabeledContent("Maximalpuls", value: "\(Int(model.body.maximumRate)) bpm") }
                if let born = model.body.birthYear, !model.body.isMaximumKnown {
                    Button("220 minus Alter übernehmen (\(220 - (year - born)))") { model.body.maximumRate = Double(220 - (year - born)); model.body.isMaximumKnown = true }
                }
            } footer: { Text("Wird ein höherer Puls gemessen, zählt der.").foregroundStyle(Color.muted) }
            Section {
                Picker("Geburtsjahr", selection: $model.body.birthYear) {
                    Text("Offen").tag(Int?.none)
                    ForEach((1930...(year - 12)).reversed(), id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                }
                Picker("Geschlecht", selection: $model.body.sex) {
                    Text("Offen").tag(DayBuilder.Body.Sex?.none)
                    Text("Weiblich").tag(DayBuilder.Body.Sex?.some(.female))
                    Text("Männlich").tag(DayBuilder.Body.Sex?.some(.male))
                }
                number("Größe", unit: "cm", value: $model.body.height)
                number("Gewicht", unit: "kg", value: $model.body.weight)
            } footer: { Text("Nur für die Kalorien. Diese Angaben verlassen dein iPhone nicht.").foregroundStyle(Color.muted) }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .navigationTitle("Körperdaten")
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Fertig") { isTyping = false } } }
    }

    private var maximum: Binding<Double> {
        Binding { model.body.maximumRate } set: { model.body.maximumRate = $0; model.body.isMaximumKnown = true }
    }

    private func number(_ title: LocalizedStringKey, unit: String, value: Binding<Double?>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("Offen", value: value, format: .number.precision(.fractionLength(0...1))).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($isTyping)
                Text(unit).foregroundStyle(Color.muted)
            }
        }
    }

    static func summary(_ body: DayBuilder.Body) -> String {
        body.weight == nil || body.height == nil || body.birthYear == nil || body.sex == nil ? String(localized: "Unvollständig") : String(localized: "Vollständig")
    }
}
