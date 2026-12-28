import SwiftUI

/// Everything that is measured, in one list.
struct BiomarkersView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var path: [Metric] = []
    @Namespace private var space

    private let groups: [(title: LocalizedStringKey, metrics: [Metric])] = [
        ("Herz", [.hrv, .resting, .average, .peak, .stress, .vo2max]),
        ("Atmung und Haut", [.respiration, .spo2, .skin]),
        ("Schlaf", [.performance, .sleep, .deep, .rem, .efficiency, .consistency, .disturbances, .debt]),
        ("Belastung und Bewegung", [.strain, .energy, .steps]),
    ]

    var body: some View {
        let key = navigator.day ?? model.currentKey, level = Level(model.day(key).score)
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.gap) {
                    ForEach(groups, id: \.metrics) { group in
                        SectionTitle(group.title)
                        Card(padding: 16) {
                            Rows {
                                ForEach(group.metrics) { metric in
                                    MetricRow(model: model, metric: metric, key: key) { path = [metric] }.matchedTransitionSource(id: metric, in: space)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Layout.margin).padding(.bottom, 32)
                .background(alignment: .top) { Aura(level: level, amount: 0.1, isMoving: false).opacity(0.7).frame(height: 420).padding(.top, -220) }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Biomarker")
            .subtitle(key == model.currentKey ? String(localized: "Heute") : key.date.formatted(.dateTime.weekday(.wide).day().month(.wide)), isSample: model.source == .sample)
            .navigationDestination(for: Metric.self) { metric in
                MetricView(model: model, metric: metric, key: key).environment(\.level, level).navigationTransition(.zoom(sourceID: metric, in: space))
            }
        }
        .environment(\.level, level)
    }
}
