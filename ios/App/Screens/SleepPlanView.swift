import SwiftUI

/// The coming night: when the light goes out, when you get up, and one switch for the alarm.
struct SleepPlanView: View {
    let model: AppModel
    @State private var now = Date.now
    @Environment(\.isSample) private var isSample
    @Environment(\.dynamicTypeSize) private var typeSize
    private var alarm: AlarmKeeper { model.alarm }
    private var isSleepMode: Bool { alarm.settings.mode == .sleep }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.gap) {
                Picker("Aufwachen", selection: Binding { alarm.settings.mode } set: { mode in withAnimation(.smooth(duration: 0.4)) { alarm.choose(mode) } }) {
                    Text("Mein Rhythmus").tag(AlarmSettings.Mode.rhythm)
                    Text("Feste Uhrzeit").tag(AlarmSettings.Mode.fixed)
                    Text("Schlafmodus").tag(AlarmSettings.Mode.sleep)
                }
                // A night that is running ends with its own button.
                .pickerStyle(.segmented).disabled(alarm.bedtime != nil).padding(.bottom, 18)
                if let plan = alarm.plan, let outlook = alarm.outlook(now) {
                    night(outlook)
                    if isSleepMode || alarm.bedtime != nil { SleepNow(model: model).padding(.bottom, 10).transition(.opacity.combined(with: .move(edge: .top))) }
                    if alarm.settings.mode == .fixed { fixedTime.transition(.opacity.combined(with: .move(edge: .top))) }
                    AlarmCard(model: model, plan: plan, now: now).padding(.top, 8)
                    facts(outlook)
                } else {
                    Text(isSleepMode ? sleepMode(Bedtime(at: now, days: model.days).need) : String(localized: "Dein Rhythmus steht nach drei Nächten. Bis dahin weckt dich eine feste Uhrzeit."))
                        .font(.title2.weight(.bold)).padding(.horizontal, 4).padding(.top, 8)
                    if isSleepMode { SleepNow(model: model).padding(.top, 12) }
                }
            }
            .padding(.horizontal, Layout.margin).padding(.top, 8).padding(.bottom, 32)
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .navigationTitle("Schlafplan")
        .subtitle(isSample: isSample)
        .toolbarTitleDisplayMode(.inline)
        .task {
            while !Task.isCancelled {
                now = .now
                alarm.update()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    // MARK: Night

    private func night(_ plan: AlarmPlan) -> some View {
        let isLate = alarm.bedtime == nil && now >= plan.night.lightsOut, isRinging = alarm.isArmed || isSleepMode
        return VStack(spacing: 0) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Licht aus").font(.cardTitle).foregroundStyle(Color.muted)
                    if isLate { Text("Jetzt").font(.number(46)).tracking(-2).lineLimit(1).minimumScaleFactor(0.6) } else { BigTime(date: plan.night.lightsOut, size: 46) }
                }
                .accessibilityElement(children: .combine)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                    Text(alarm.bedtime == nil && isSleepMode ? "Wecker etwa" : isRinging ? "Wecker" : "Aufwachen").font(.cardTitle).foregroundStyle(Color.muted)
                    BigTime(date: plan.night.wake, size: 46)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
            NightValley(night: plan.night, recent: plan.recent, now: alarm.bedtime == nil ? now : plan.night.lightsOut, isArmed: isRinging)
                .padding(.horizontal, -Layout.margin).frame(height: 190)
            Text(sentence(plan)).font(.body.weight(.medium)).foregroundStyle(Color.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 10)
        }
        .padding(.bottom, 6)
        .animation(.snappy(duration: 0.3), value: plan.night)
    }

    private func sleepMode(_ need: Double) -> String {
        String(localized: "Tippe, wenn du das Licht ausmachst. Geweckt wirst du nach \(Words.clock(need)) h Schlaf, nicht zu einer festen Uhrzeit.")
    }

    private func sentence(_ plan: AlarmPlan) -> String {
        let night = plan.night, share = night.share(at: now)
        if alarm.bedtime != nil { return String(localized: "Der Schlafmodus läuft. Geweckt wirst du, sobald du genug geschlafen hast.") }
        if isSleepMode { return sleepMode(night.need) }
        if model.day(plan.morning).night != nil, now > night.lightsOut { return String(localized: "Noch \(Words.clock(night.wake.timeIntervalSince(now) / 60)) h, dann ist die Nacht vorbei.") }
        if share < 0.995 { return String(localized: "Das sind noch \(Int((share * 100).rounded())) % von den \(Words.clock(night.need)) h, die du heute brauchst.") }
        if alarm.settings.mode == .fixed { return String(localized: "Dann bekommst du den ganzen Schlaf, den du heute brauchst.") }
        return String(localized: "Aufstehen wie sonst, und davor der ganze Schlaf, den du heute brauchst.")
    }

    private var fixedTime: some View {
        let time = Binding { Calendar.current.date(bySettingHour: alarm.settings.fixed / 60, minute: alarm.settings.fixed % 60, second: 0, of: .now) ?? .now } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            alarm.wake(at: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
        // Opens on a tap. A wheel lying on the page would turn when you scroll past it, and the alarm with it.
        return Card {
            DatePicker("Aufwachen um", selection: time, displayedComponents: .hourAndMinute).datePickerStyle(.compact).font(.headline)
        }
    }

    // MARK: What it brings

    private func facts(_ plan: AlarmPlan) -> some View {
        Card {
            Rows {
                if let steady = steadiness(plan) { FactRow(title: "Schlafkonsistenz", value: Words.number(steady), unit: "%", note: comparison(steady)) }
                FactRow(title: "Schlafbedarf", value: Words.clock(plan.night.need), unit: "h")
                if plan.night.awake >= 1 { FactRow(title: "Zeit im Bett", value: Words.clock(plan.night.need + plan.night.awake), unit: "h", note: String(localized: "Nachts liegst du sonst etwa \(Words.duration(plan.night.awake)) wach")) }
            }
            if !plan.recent.isEmpty {
                Text("Die Linien hinter der Nacht sind deine letzten Nächte. Je enger sie liegen, desto höher die Konsistenz.").font(.footnote).foregroundStyle(Color.muted).padding(.top, 8)
            }
        }
    }

    private func steadiness(_ plan: AlarmPlan) -> Double? { SleepPlan.consistency(plan.night.night(at: now), before: Array(plan.recent.prefix(4))) }

    /// Against what your rhythm would bring, or against last night.
    private func comparison(_ steady: Double) -> String? {
        var rhythm = alarm.settings
        rhythm.mode = .rhythm
        if alarm.settings.mode != .rhythm {
            return AlarmPlan(rhythm, days: model.days, now: now).flatMap(steadiness).map { String(localized: "Nach deinem Rhythmus \(Words.number($0)) %") }
        }
        return model.day(model.currentKey).consistency.map { String(localized: "Letzte Nacht \(Words.number($0)) %") }
    }
}

/// One switch. Below it stands what iPhone and strap really have.
private struct AlarmCard: View {
    let model: AppModel
    var plan: AlarmPlan
    var now: Date
    @Environment(\.openURL) private var openURL
    private var alarm: AlarmKeeper { model.alarm }
    private var isOn: Bool { alarm.settings.isOn }
    private var isAsleep: Bool { alarm.bedtime != nil }
    /// In sleep mode the switch is about the evening on which nobody says good night.
    private var isNet: Bool { alarm.settings.mode == .sleep && !isAsleep }

    var body: some View {
        Card {
            if isAsleep { heading } else {
                Toggle(isOn: Binding { isOn } set: { isOn in Task { await alarm.turn(isOn) } }) { heading }.tint(Color(hex: 0x1FB457))
            }
            if isOn || isAsleep {
                Rows {
                    ForEach(states.all, id: \.symbol) { AlarmStateRow(state: $0) }
                    if !isAsleep, !isNet || plan.isSkipped {
                        Button { withAnimation(.snappy) { plan.isSkipped ? alarm.unskip() : alarm.skip() } } label: {
                            Text(plan.isSkipped ? "Doch wecken lassen" : isToday ? "Nur heute auslassen" : "Nur morgen auslassen").font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.quiet)
                    }
                }
                .padding(.top, 16).transition(.opacity)
            } else if let left = leftover {
                AlarmStateRow(state: left).padding(.top, 8).transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.3), value: isOn)
        .sensoryFeedback(.success, trigger: isSet) { _, isSet in isSet }
        .sensoryFeedback(.selection, trigger: plan.isSkipped)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.weight(.bold))
            Text(line).font(.subheadline).monospacedDigit().foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true).contentTransition(.opacity)
        }
    }

    private var isToday: Bool { Calendar.current.isDateInToday(plan.night.wake) }
    private var title: LocalizedStringKey { isNet ? "Falls du es vergisst" : isToday ? "Wecker heute" : "Wecker morgen" }
    private var line: String {
        if isNet, !isOn { return String(localized: "Ohne Tippen klingelt kein Wecker.") }
        if isNet, !plan.isSkipped { return String(localized: "Ohne Tippen klingelt er um \(Words.time(plan.next.wake)), wie sonst.") }
        guard isOn || isAsleep else { return String(localized: "Einmal an, stellt er sich jeden Tag von allein.") }
        if plan.isSkipped { return String(localized: "Bleibt aus. Weiter geht es \(plan.next.wake.formatted(.dateTime.weekday(.wide))) um \(Words.time(plan.next.wake)).") }
        return String(localized: "\(Words.time(plan.night.wake)), in \(Words.duration(max(plan.night.wake.timeIntervalSince(now) / 60, 0)))")
    }

    private var isSet: Bool { (isOn || isAsleep) && states.isSet }
    private var states: AlarmStates { AlarmStates(model: model, plan: plan, now: now, openURL: openURL) }

    /// Switched off while the strap was away: it rings all the same until it has been told.
    private var leftover: AlarmStates.State? {
        guard alarm.bedtime == nil, let time = alarm.strap?.time, time > now, model.strapName != nil else { return nil }
        return .init(symbol: "applewatch.side.right", name: "Band", text: String(localized: "Hat noch \(Words.time(time)). Das verschwindet, sobald es in der Nähe ist."))
    }
}

/// What iPhone and strap really have.
struct AlarmStates {
    let model: AppModel
    var plan: AlarmPlan
    var now: Date
    var openURL: OpenURLAction
    private var alarm: AlarmKeeper { model.alarm }

    struct State {
        var symbol: String
        var name: LocalizedStringKey
        var text: String
        var isSet = false
        var action: (title: LocalizedStringKey, run: () -> Void)?
    }

    var isSet: Bool { all.allSatisfy(\.isSet) }
    var all: [State] { [phone, strap] + (alarm.mayRemind == false ? [notice] : []) }
    private func openSettings() { openURL(URL(string: UIApplication.openSettingsURLString)!) }

    /// The morning after the one that is left out.
    private var later: String? { plan.isSkipped ? String(localized: "Für \(plan.next.wake.formatted(.dateTime.weekday(.wide))) gestellt") : nil }

    var phone: State {
        var state = State(symbol: "iphone", name: "iPhone", text: String(localized: "Wird gestellt"))
        if alarm.mayRing == false {
            state.text = String(localized: "Darf dich noch nicht wecken")
            state.action = ("Erlauben", openSettings)
        } else if alarm.mayRing == nil || alarm.hasFailed {
            state.text = String(localized: "Noch nicht gestellt")
            state.action = ("Stellen", { [alarm] in Task { await alarm.askToRing() } })
        } else if alarm.phone == plan.rings {
            state.text = later ?? String(localized: "Klingelt, auch wenn es lautlos ist")
            state.isSet = true
        }
        return state
    }

    var strap: State {
        var state = State(symbol: "applewatch.side.right", name: "Band", text: String(localized: "Wird gestellt"))
        let isRight = alarm.strap?.time == plan.next.wake
        if isRight, alarm.strap?.proof == .confirmed {
            state.text = later ?? String(localized: "Vibriert, auch ohne dein iPhone")
            state.isSet = true
        } else if model.strapName == nil {
            state.text = String(localized: "Keins verbunden")
        } else if model.phase != .connected {
            state.text = old.map { String(localized: "Hat noch \(Words.time($0)). Das ändert sich, sobald es in der Nähe ist.") } ?? String(localized: "Wird gestellt, sobald es in der Nähe ist")
        } else if isRight, alarm.strap?.proof == .refused {
            state.text = String(localized: "Hat den Wecker nicht angenommen")
        } else if isRight, alarm.strap?.proof == .accepted {
            state.text = String(localized: "Hat zugesagt, aber noch nicht bestätigt")
        } else if model.receiving != nil {
            state.text = String(localized: "Überträgt noch, danach wird es gestellt")
        }
        return state
    }

    private var notice: State {
        State(symbol: "bell.slash", name: "Erinnerung am Abend", text: String(localized: "Mitteilungen sind aus"), action: ("Erlauben", openSettings))
    }

    /// Another time than the one it should have, and still to come.
    private var old: Date? { alarm.strap?.time.flatMap { $0 > now && $0 != plan.next.wake ? $0 : nil } }
}

struct AlarmStateRow: View {
    var state: AlarmStates.State
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: state.symbol).font(.body.weight(.medium)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.name).font(.body)
                Text(state.text).font(.footnote).monospacedDigit().foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action = state.action {
                Button(action: action.run) {
                    Text(action.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.paper).padding(.horizontal, 14).frame(minHeight: 36)
                        .background(Color.ink, in: .capsule).padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
            } else if state.isSet {
                Image(systemName: "checkmark").font(.footnote.weight(.bold)).transition(.scale.combined(with: .opacity)).accessibilityLabel("Gestellt")
            }
        }
        .padding(.vertical, 11)
        .animation(.snappy, value: state.isSet)
        .accessibilityElement(children: state.action == nil ? .combine : .contain)
    }
}

/// The coming night in short, on the day's page in the evening and on the sleep page.
struct NightCard: View {
    let model: AppModel
    var plan: AlarmPlan
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isAsleep = model.alarm.bedtime != nil, isWaiting = !isAsleep && model.alarm.settings.mode == .sleep, isRinging = model.alarm.isArmed || isWaiting
        Card {
            HStack(spacing: 6) {
                Text(isAsleep ? "Schlafmodus" : "Heute Nacht").font(.headline)
                Spacer(minLength: 8)
                Group {
                    Image(systemName: isWaiting ? "moon.fill" : isConfirmed ? "checkmark" : isRinging ? "alarm.fill" : "alarm").font(.caption.weight(.semibold))
                    Text(isWaiting ? "Schlafmodus" : isConfirmed ? "Bestätigt" : isRinging ? "Wecker an" : plan.isSkipped ? "Diesmal ohne Wecker" : "Wecker aus").font(.subheadline.weight(.medium))
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).opacity(0.7)
                }
                .foregroundStyle(isRinging ? Color.ink : .muted)
            }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                value("Licht aus", isAsleep || .now < plan.night.lightsOut ? Words.time(plan.night.lightsOut) : String(localized: "Jetzt"))
                value("Aufwachen", Words.time(plan.night.wake))
                value("Schlaf", Words.clock(plan.night.need * (isAsleep ? 1 : plan.night.share(at: .now))), unit: "h")
            }
            .padding(.top, 12)
        }
        .foregroundStyle(Color.ink)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var isConfirmed: Bool { model.alarm.settings.isOn && !plan.isSkipped && model.alarm.settings.confirmed == plan.morning }

    private func value(_ title: LocalizedStringKey, _ text: String, unit: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.label).foregroundStyle(Color.muted)
            Amount(value: text, unit: unit, font: .system(.title2, weight: .bold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension AlarmPlan {
    /// From four hours before the light goes out until it is time to get up.
    func isNear(_ now: Date = .now) -> Bool { now > night.lightsOut.addingTimeInterval(-4 * 3600) }
}
