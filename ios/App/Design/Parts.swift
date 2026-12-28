import SwiftUI

// MARK: Surfaces

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.card, in: .rect(cornerRadius: Layout.radius))
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Color.hairline).frame(height: 1) }
}

struct SectionTitle: View {
    var text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        Text(text).font(.section).padding(.top, 22).padding(.bottom, 2).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }
}

/// Number and unit on one baseline.
struct Amount: View {
    var value: String?
    var unit: String?
    var font = Font.cardNumber
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value ?? "–").font(font).foregroundStyle(value == nil ? Color.faint : .ink).contentTransition(.numericText())
            if let unit, value != nil { Text(unit).font(.subheadline.weight(.medium)).foregroundStyle(Color.muted) }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

struct FactRow: View {
    var title: LocalizedStringKey
    var value: String?
    var unit: String?
    var note: String?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let note { Text(note).font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            Amount(value: value, unit: unit, font: .rowNumber).layoutPriority(1)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

/// Rows in a card, separated by hairlines.
struct Rows<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    row
                    if row.id != rows.last?.id { Hairline() }
                }
            }
        }
        .padding(.vertical, -6)
    }
}

// MARK: Small instruments

/// How much of the whole is filled. Two marks hold the target in place, also when the bar has reached it.
struct Meter: View {
    var value: Double
    var target: ClosedRange<Double>?
    var tint = Color.ink
    var height: CGFloat = 5
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track)
                if let target {
                    Capsule().fill(Color.white.opacity(0.26))
                        .frame(width: max(width * (target.upperBound - target.lowerBound), 4)).offset(x: width * target.lowerBound)
                }
                if value > 0 { Capsule().fill(tint).frame(width: max(width * min(value, 1), height)) }
                if let target {
                    ForEach([target.lowerBound, target.upperBound], id: \.self) { bound in
                        Rectangle().fill(value > bound ? Color.black : Color.ink).frame(width: 2).offset(x: width * bound - 1)
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Today's value against your usual range.
struct RangeMeter: View {
    var value: Double
    var usual: ClosedRange<Double>
    var tint = Color.ink
    var body: some View {
        GeometryReader { proxy in
            let spread = max(usual.upperBound - usual.lowerBound, 0.001)
            let low = min(usual.lowerBound - spread, value - spread * 0.2), high = max(usual.upperBound + spread, value + spread * 0.2)
            let place = { (x: Double) in proxy.size.width * (x - low) / (high - low) }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track).frame(height: 5)
                Rectangle().fill(Color.white.opacity(0.34)).frame(width: place(usual.upperBound) - place(usual.lowerBound), height: 5).offset(x: place(usual.lowerBound))
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 4, height: 18).offset(x: place(value) - 2)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}

/// A quiet line of the last days with today as a dot.
struct Spark: View {
    var values: [Double?]
    var tint = Color.ink
    var body: some View {
        Canvas { context, size in
            let known = values.compactMap(\.self)
            guard let low = known.min(), let high = known.max() else { return }
            let span = max(high - low, abs(high) * 0.02, 0.001)
            let points = values.enumerated().compactMap { index, value in
                value.map { CGPoint(x: 4 + CGFloat(index) * (size.width - 8) / CGFloat(max(values.count - 1, 1)),
                                    y: size.height - 4 - CGFloat(($0 - low) / span) * (size.height - 8)) }
            }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(.white.opacity(0.42)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            if values.last != nil, values.last! != nil, let last = points.last {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)), with: .color(tint))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Beats with your heart.
struct BeatDot: View {
    var beat: Date?
    var size: CGFloat = 8
    /// The colour of the day, unless the dot sits on a value with a colour of its own.
    var tint: Color?
    @Environment(\.level) private var level
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let swing = reduceMotion ? 0.0 : 1, tint = tint ?? level.tint
        Circle().fill(tint).frame(width: size, height: size)
            .keyframeAnimator(initialValue: 0.0, trigger: beat) { dot, lift in
                dot.scaleEffect(1 + swing * lift * 0.55)
                    .background { Circle().fill(tint.opacity(swing * 0.35 * lift)).scaleEffect(1 + lift * 2.2) }
            } keyframes: { _ in
                CubicKeyframe(1, duration: 0.10)
                SpringKeyframe(0, duration: 0.5, spring: .smooth)
            }
            .accessibilityHidden(true)
    }
}

// MARK: Buttons

struct QuietButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .animation(.snappy(duration: configuration.isPressed ? 0.08 : 0.28), value: configuration.isPressed)
    }
}

struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).foregroundStyle(Color.paper)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Color.ink.opacity(isEnabled ? 1 : 0.35), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == QuietButtonStyle { static var quiet: QuietButtonStyle { QuietButtonStyle() } }
extension ButtonStyle where Self == ProminentButtonStyle { static var prominent: ProminentButtonStyle { ProminentButtonStyle() } }

// MARK: Pages

/// A detail page: the day's light, a big number, then cards.
struct DetailPage<Header: View, Content: View>: View {
    var title: LocalizedStringKey
    var amount = 0.25
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @Environment(\.level) private var level
    @Environment(\.isSample) private var isSample

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.gap) {
                header.padding(.horizontal, 4).padding(.top, 6).padding(.bottom, 14)
                content
            }
            .padding(.horizontal, Layout.margin)
            .padding(.bottom, 32)
            .background(alignment: .top) {
                Aura(level: level, amount: amount, isMoving: false).opacity(0.75).frame(height: 460).padding(.top, -160)
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .navigationTitle(title)
        .subtitle(isSample: isSample)
        .toolbarTitleDisplayMode(.inline)
    }
}

/// The number a page is about.
struct Figure: View {
    var value: String?
    var unit: String?
    var line: String?
    var rating: Rating?
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(value + "\u{200A}").font(.number(76)).tracking(-3).contentTransition(.numericText())
                    if let unit { Text(unit).font(.title2.weight(.semibold)).foregroundStyle(Color.ink.opacity(0.75)) }
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.vertical, -6)
            }
            // Without a number the sentence is all there is to say.
            if let line { Text(line).font(value == nil ? .title2.weight(.bold) : .body.weight(.medium)).foregroundStyle(Color.ink.opacity(value == nil ? 1 : 0.85)).fixedSize(horizontal: false, vertical: true) }
            if let rating {
                HStack(spacing: 7) {
                    Image(systemName: rating.symbol).font(.system(size: 11, weight: .heavy))
                    Text(rating.words).font(.body.weight(.semibold))
                }
                .foregroundStyle(rating.verdict == .usual ? Color.ink.opacity(0.85) : rating.tint).padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Explanations wait behind a tap.
struct Explanation: View {
    var title: LocalizedStringKey
    var text: LocalizedStringKey
    @State private var isOpen = false
    var body: some View {
        Card {
            Button { withAnimation(.snappy) { isOpen.toggle() } } label: {
                HStack {
                    Text(title).font(.body.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.muted).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            if isOpen { Text(text).font(.subheadline).foregroundStyle(Color.muted).padding(.top, 10).transition(.opacity) }
        }
        .padding(.top, 8)
    }
}
