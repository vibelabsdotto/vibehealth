import SwiftUI

/// Top of every detail screen: the number in the sky, its course as the horizon.
struct HorizonHeader<Figure: View>: View {
    var profile: Profile?
    /// Position between 0 and 1 and what is written there.
    var axis: [(Double, String)] = []
    var limit: Double = 1
    var band: CGFloat = 132
    var reading: (Double) -> String? = { _ in nil }
    /// Marks the last point as the one the number belongs to.
    var isEndMarked = false
    @ViewBuilder var figure: Figure

    static var height: CGFloat { 372 }
    @State private var scrub: Double?
    @State private var rise = 0.0
    @State private var width: CGFloat = 393
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let base: CGFloat = 26

    var body: some View {
        ZStack(alignment: .topLeading) {
            palette.sky.visualEffect { content, proxy in
                content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.5)
            }
            figure
                .foregroundStyle(palette.text)
                .opacity(scrub == nil ? 1 : 0.3)
                .padding(.horizontal, Layout.margin)
                .padding(.top, 116)
                .visualEffect { content, proxy in
                    content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.35)
                }
            if let profile {
                profile.shape(band: band, base: base, rise: rise).fill(palette.ground).accessibilityHidden(true)
                ForEach(axis, id: \.0) { position, label in
                    Text(label).font(.label).monospacedDigit().foregroundStyle(palette.secondary)
                        .position(x: min(max(position * width, 20), width - 20), y: Self.height - 12)
                }
                .accessibilityHidden(true)
                if isEndMarked, scrub == nil {
                    Circle().fill(palette.accent).stroke(palette.ground, lineWidth: 2.5).frame(width: 13, height: 13)
                        .position(x: width - 9, y: Self.height - base - band * profile.height(at: 1) * rise)
                        .accessibilityHidden(true)
                }
                if let scrub, let text = reading(scrub) {
                    let y = Self.height - base - band * profile.height(at: scrub)
                    Rectangle().fill(palette.text).frame(width: 1, height: max(y - 134, 0)).position(x: scrub * width, y: 134 + max(y - 134, 0) / 2)
                    Circle().fill(palette.text).frame(width: 9, height: 9).position(x: scrub * width, y: y)
                    Text(text).font(.readout).foregroundStyle(palette.text)
                        .frame(maxWidth: .infinity).padding(.top, 108)
                }
            } else {
                Rectangle().fill(palette.ground).frame(height: base).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(HorizontalPan(isEnabled: profile != nil) { x in
            let next = min(max(x / max(width, 1), 0), limit)
            if scrub == nil { withAnimation(.easeOut(duration: 0.15)) { scrub = next } } else { scrub = next }
        } onEnd: { withAnimation(.easeOut(duration: 0.25)) { scrub = nil } })
        .sensoryFeedback(.selection, trigger: scrub.flatMap(reading)) { $0 != nil && $1 != nil }
        .onAppear {
            guard rise == 0 else { return }
            withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.06).delay(0.12)) { rise = 1 }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Scroll view with the header on top and the ground below.
struct DetailPage<Header: View, Content: View>: View {
    @ViewBuilder var header: Header
    @ViewBuilder var content: Content
    @State private var isScrolled = false
    @Environment(\.palette) private var palette

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, Layout.margin)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.ground)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background { VStack(spacing: 0) { palette.top; palette.ground }.ignoresSafeArea() }
        .scrollEdgeEffectHidden(!isScrolled, for: .top)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 40 } action: { isScrolled = $1 }
        .toolbarTitleDisplayMode(.inline)
        .foregroundStyle(palette.text)
    }
}

struct Figure: View {
    var label: LocalizedStringKey
    var value: String
    var unit: String?
    var line: String?
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.label)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.system(size: 76, weight: .heavy).width(.compressed)).monospacedDigit().tracking(-1)
                if let unit { Text(unit).font(.title3.weight(.medium)) }
            }
            .padding(.top, -8).padding(.bottom, -3)
            if let line { Text(line).font(.subheadline) }
        }
    }
}

struct SectionTitle: View {
    var text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        Text(text).font(.title3.weight(.semibold)).padding(.top, 34).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
    }
}

/// Name on the left, number on the right.
struct FactRow: View {
    var title: LocalizedStringKey
    var value: String
    var unit: String?
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.body)
                Spacer()
                Text(value).font(.title3.weight(.semibold).width(.condensed)).monospacedDigit()
                if let unit { Text(unit).font(.subheadline).foregroundStyle(palette.secondary) }
            }
            .padding(.vertical, 13)
            Hairline()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Where today lies within what is normal for you.
struct RangeBar: View {
    var value: Double
    var usual: ClosedRange<Double>
    @Environment(\.palette) private var palette
    var body: some View {
        GeometryReader { proxy in
            let spread = max(usual.upperBound - usual.lowerBound, 0.001)
            let low = min(usual.lowerBound - spread, value - spread * 0.15), high = max(usual.upperBound + spread, value + spread * 0.15)
            let place = { (value: Double) in CGFloat((value - low) / (high - low)) * proxy.size.width }
            ZStack(alignment: .leading) {
                Capsule().fill(palette.text.opacity(0.10)).frame(height: 6)
                Capsule().fill(palette.text.opacity(0.22)).frame(width: place(usual.upperBound) - place(usual.lowerBound), height: 6)
                    .offset(x: place(usual.lowerBound))
                Circle().fill(palette.accent).stroke(palette.ground, lineWidth: 2.5).frame(width: 16, height: 16).offset(x: place(value) - 8)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }
}
