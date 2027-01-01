import SwiftUI

/// Good night: one tap, and the alarm waits until you have slept enough.
struct SleepNow: View {
    let model: AppModel
    var now = Date.now

    var body: some View {
        if model.alarm.bedtime == nil {
            let night = Bedtime(at: now, days: model.days), usual = model.alarm.isArmed ? model.alarm.plan?.night.wake : nil
            let isOther = usual.map { abs($0.timeIntervalSince(night.wake)) > 600 } ?? false
            VStack(spacing: 8) {
                Button { Task { await model.alarm.goodNight() } } label: { Label("Jetzt schlafen", systemImage: "moon.fill") }.buttonStyle(.prominent)
                Text(isOther ? "Weckt dich nach \(Words.clock(night.need)) h Schlaf, etwa um \(Words.time(night.wake)) statt \(Words.time(usual!))." : "Weckt dich nach \(Words.clock(night.need)) h Schlaf, etwa um \(Words.time(night.wake)).")
                    .font(.footnote).monospacedDigit().foregroundStyle(Color.muted).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
        } else {
            Button { model.alarm.isNightShown = true } label: { Label("Schlafmodus öffnen", systemImage: "moon.fill") }.buttonStyle(.prominent)
        }
    }
}

/// The night while it runs. Dark, and nothing on it but the alarm and your Vibe, fast asleep.
struct BedtimeView: View {
    let model: AppModel
    var bedtime: Bedtime
    @State private var now = Date.now
    @State private var isAsking = false
    @Environment(\.openURL) private var openURL
    @Environment(\.isSample) private var isSample
    private var alarm: AlarmKeeper { model.alarm }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                sleeper.padding(.top, 12)
                VStack(spacing: 2) {
                    Text("Wecker").font(.cardTitle).foregroundStyle(Color.muted)
                    BigTime(date: bedtime.wake, size: 76).animation(.snappy, value: bedtime.wake)
                }
                .accessibilityElement(children: .combine).padding(.top, 18)
                Text(sentence).font(.body.weight(.medium)).monospacedDigit().foregroundStyle(Color.ink.opacity(0.75)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 20).padding(.top, 4)
                if let plan = alarm.plan { states(plan).padding(.top, 20) }
            }
            .frame(maxWidth: .infinity).padding(.horizontal, Layout.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
        .safeAreaInset(edge: .top, spacing: 0) { bar }
        .safeAreaInset(edge: .bottom, spacing: 0) { controls }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(Color.ink)
        .persistentSystemOverlays(.hidden)
        .accessibilityAddTraits(.isModal)
        .sensoryFeedback(.success, trigger: bedtime.start, condition: { _, _ in true })
        .task {
            while !Task.isCancelled {
                now = .now
                alarm.update()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private var bar: some View {
        HStack {
            Text(isSample ? "Schlafmodus, Beispieldaten" : "Schlafmodus").font(.subheadline.weight(.semibold)).foregroundStyle(Color.muted)
            Spacer()
            Button { alarm.isNightShown = false } label: {
                Image(systemName: "chevron.down").font(.body.weight(.semibold)).foregroundStyle(Color.muted).frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.quiet).accessibilityLabel("Zurück zur App")
        }
        .padding(.leading, Layout.margin + 4).padding(.trailing, Layout.margin - 8)
    }

    /// The ring closes with the sleep you have had.
    private var sleeper: some View {
        let share = min((bedtime.slept ?? 0) / max(bedtime.need, 1), 1)
        return ZStack {
            Circle().stroke(Color.ink.opacity(0.08), lineWidth: 5)
            Circle().trim(from: 0, to: share)
                .stroke(AngularGradient(colors: [Stage.deep.tint, Stage.light.tint], center: .center, startAngle: .zero, endAngle: .degrees(360 * max(share, 0.05))), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90)).opacity(share > 0 ? 1 : 0).animation(.smooth(duration: 1.2), value: share)
            CreatureView(creature: creature).padding(20).saturation(0.85).brightness(-0.08)
        }
        .frame(width: 262, height: 262)
    }

    /// The Vibe of the day that is ending, with its eyes closed.
    private var creature: Creature {
        var creature = model.creature(DayKey(bedtime.start.addingTimeInterval(-6 * 3600)))
        creature.mood = nil
        return creature
    }

    private var sentence: String {
        if bedtime.isByHand { return String(localized: "Diese Zeit hast du selbst gestellt.") }
        let need = Words.clock(bedtime.need)
        if let slept = bedtime.slept, slept >= 1 { return String(localized: "\(Words.clock(min(slept, bedtime.need))) von \(need) h geschlafen") }
        if model.strapName == nil { return String(localized: "Dann hast du deine \(need) h Schlaf.") }
        return String(localized: "Dann hast du deine \(need) h Schlaf.\nLiegst du wach, rückt er nach.")
    }

    /// In the dark one line is enough, unless something is missing.
    @ViewBuilder private func states(_ plan: AlarmPlan) -> some View {
        let states = AlarmStates(model: model, plan: plan, now: now, openURL: openURL), open = [states.phone, states.strap].filter { !$0.isSet }
        if open.isEmpty {
            Label("iPhone und Band sind gestellt", systemImage: "checkmark").font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
        } else {
            Rows { ForEach(open, id: \.symbol) { AlarmStateRow(state: $0) } }.padding(.horizontal, 4)
        }
    }

    private var controls: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                DatePicker("Wecker ändern", selection: Binding { bedtime.wake } set: { alarm.wake(at: next($0)) }, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.compact).font(.body.weight(.medium))
                if bedtime.isByHand {
                    Button { withAnimation(.snappy) { alarm.wake(at: nil) } } label: {
                        Image(systemName: "arrow.uturn.backward").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.quiet).accessibilityLabel("Wieder nach deinem Schlaf")
                }
            }
            .padding(.horizontal, 4)
            Button { isAsking = true } label: {
                Text("Ich bin wach").font(.headline).frame(maxWidth: .infinity, minHeight: 54).background(Color.ink.opacity(0.12), in: .capsule).contentShape(Capsule())
            }
            .buttonStyle(.quiet)
            // One wrong tap in the dark must not cost the alarm.
            .confirmationDialog("Schlafmodus beenden?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Ausschalten") { alarm.goodMorning() }
                Button("Weiterschlafen", role: .cancel) {}
            } message: { Text("Der Wecker um \(Words.time(bedtime.wake)) geht dann nicht.") }
        }
        .padding(.horizontal, Layout.margin).padding(.top, 12).padding(.bottom, 8)
        .background(Color.black)
    }

    /// The picker only knows a time of day. It means the next one.
    private func next(_ date: Date) -> Date {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return Calendar.current.nextDate(after: .now, matching: parts, matchingPolicy: .nextTime) ?? date
    }
}
