import SwiftUI
import EQCore

/// Mørkt «Cockpit»-tema: farger og felles byggeklosser for alle skjermene.
enum CQ {
    static let bg = Color(cqHex: 0x0B0F14)
    static let surface = Color(cqHex: 0x131A22)
    static let surfaceActive = Color(cqHex: 0x16202A)
    static let line = Color(cqHex: 0x1F2A36)
    static let grid = Color(cqHex: 0x1B2530)
    static let text = Color(cqHex: 0xE8EEF4)
    static let muted = Color(cqHex: 0x8A9AAD)
    static let accent = Color(cqHex: 0x2DD4BF)
    static let accentInk = Color(cqHex: 0x04211E)
    static let amber = Color(cqHex: 0xF59E0B)
    static let violet = Color(cqHex: 0xA78BFA)
    static let measured = Color(cqHex: 0x6B7B8D)
    static let warning = Color(cqHex: 0xFBBF24)

    /// «+2», «−1.5» osv.
    static func db(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%+.0f", v) : String(format: "%+.1f", v)
    }

    /// Korte båndnavn som får plass under en glidebryter.
    static func shortBandName(_ name: String) -> String {
        switch name {
        case "Lav mellomtone": return "Lav-mid"
        case "Høy mellomtone": return "Høy-mid"
        case "Mellomtone": return "Mid"
        default: return name
        }
    }
}

extension Color {
    init(cqHex hex: UInt32) {
        let r: Double = Double((hex >> 16) & 0xFF) / 255
        let g: Double = Double((hex >> 8) & 0xFF) / 255
        let b: Double = Double(hex & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

// MARK: kort og overskrifter

struct CQCard: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CQ.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(CQ.line, lineWidth: 1))
    }
}

extension View {
    func cqCard(padding: CGFloat = 16) -> some View { modifier(CQCard(padding: padding)) }
}

/// Liten overskrift med store bokstaver («PROFIL», «STEG 4»).
struct CQOverline: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(1)
            .foregroundStyle(CQ.muted)
    }
}

/// Hjelpetekst under et kort.
struct CQFootnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(CQ.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

// MARK: knapper

struct CQPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CQPrimaryButtonBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct CQPrimaryButtonBody<L: View>: View {
    let label: L
    let pressed: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        label
            .font(.title3.weight(.bold))
            .foregroundStyle(CQ.accentInk)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(CQ.accent.opacity(pressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: CQ.accent.opacity(enabled ? 0.35 : 0), radius: 16)
            .opacity(enabled ? 1 : 0.4)
    }
}

struct CQSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CQSecondaryButtonBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct CQSecondaryButtonBody<L: View>: View {
    let label: L
    let pressed: Bool
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        label
            .font(.body.weight(.semibold))
            .foregroundStyle(CQ.accent)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(CQ.surfaceActive.opacity(pressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(CQ.accent.opacity(0.5), lineWidth: 1))
            .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: steg og fremdrift

/// Én rad i en stegliste: ferdig, aktiv eller ikke startet.
struct CQStepRow: View {
    enum Status { case done, active, todo }
    let title: String
    var detail: String? = nil
    let status: Status
    var chevron: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            icon.font(.title3)
            Text(title)
                .font(.body.weight(status == .active ? .semibold : .regular))
                .foregroundStyle(status == .todo ? CQ.muted : CQ.text)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if let detail {
                Text(detail)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(status == .active ? CQ.accent : CQ.muted)
            }
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(CQ.muted)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(status == .active ? CQ.surfaceActive : Color.clear)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(CQ.accent)
        case .active: Image(systemName: "smallcircle.filled.circle").foregroundStyle(CQ.accent)
        case .todo: Image(systemName: "circle").foregroundStyle(CQ.muted.opacity(0.6))
        }
    }
}

/// Skillelinje mellom rader i et kort.
struct CQDivider: View {
    var body: some View { Rectangle().fill(CQ.line).frame(height: 1) }
}

/// Segmentert fremdriftslinje, ett segment per steg (0…1 i hvert).
struct CQSegments: View {
    let progress: [Double]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(progress.indices, id: \.self) { i in
                CQSegment(fraction: progress[i])
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

private struct CQSegment: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            let w: CGFloat = g.size.width * CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(CQ.line)
                Capsule().fill(CQ.accent).frame(width: w)
            }
        }
    }
}

// MARK: glidebrytere

/// Anbefalte verdier vist som loddrette glidebrytere, slik de står i bilen.
struct CQFaderBank: View {
    let profile: EQProfile
    let values: [Double]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(profile.bands.enumerated()), id: \.offset) { k, band in
                let r = profile.range(band)
                CQFader(value: k < values.count ? values[k] : 0, lo: r.min, hi: r.max,
                        name: CQ.shortBandName(band.name))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

struct CQFader: View {
    let value: Double
    let lo: Double
    let hi: Double
    let name: String
    var height: CGFloat = 170

    var body: some View {
        VStack(spacing: 8) {
            Text(CQ.db(value))
                .font(.headline.monospacedDigit())
                .foregroundStyle(CQ.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            track.frame(width: 30, height: height)
            Text(name)
                .font(.caption)
                .foregroundStyle(CQ.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(CQ.db(value))")
    }

    private var track: some View {
        let span: Double = max(hi - lo, 0.001)
        let h: Double = Double(height)
        let y: Double = (hi - min(max(value, lo), hi)) / span * h
        let y0: Double = (hi - min(max(0, lo), hi)) / span * h
        let top: Double = min(y, y0)
        let fill: Double = abs(y - y0)
        return ZStack(alignment: .top) {
            Capsule().fill(CQ.line).frame(width: 6)
            Rectangle().fill(Color(cqHex: 0x3A4856)).frame(width: 20, height: 2).offset(y: CGFloat(y0 - 1))
            Capsule().fill(CQ.accent).frame(width: 6, height: CGFloat(fill)).offset(y: CGFloat(top))
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(CQ.text)
                .frame(width: 28, height: 20)
                .shadow(color: CQ.accent.opacity(0.6), radius: 7)
                .offset(y: CGFloat(y - 10))
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: bil sett ovenfra

/// Bilen sett ovenfra med høyttalere, førerens hode og målepunktene rundt det.
struct CQCarDiagram: View {
    /// Antall posisjoner som er målt.
    let measured: Int

    private var slots: Int { min(max(5, measured + 1), 8) }

    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = min(size.width / 160, size.height / 264)
            ctx.translateBy(x: (size.width - 160 * s) / 2, y: (size.height - 264 * s) / 2)
            ctx.scaleBy(x: s, y: s)
            drawCar(&ctx)
            drawPoints(&ctx)
        }
        .accessibilityElement()
        .accessibilityLabel("Bilen sett ovenfra. \(measured) målepunkter rundt hodet er målt.")
    }

    private func drawCar(_ ctx: inout GraphicsContext) {
        let edge = Color(cqHex: 0x2C3A48)
        let carBody = Path(roundedRect: CGRect(x: 20, y: 0, width: 120, height: 264), cornerRadius: 54)
        ctx.fill(carBody, with: .color(Color(cqHex: 0x18212B)))
        ctx.stroke(carBody, with: .color(edge), lineWidth: 2)

        var front = Path()
        front.move(to: CGPoint(x: 36, y: 70))
        front.addQuadCurve(to: CGPoint(x: 124, y: 70), control: CGPoint(x: 80, y: 52))
        front.addLine(to: CGPoint(x: 118, y: 98))
        front.addQuadCurve(to: CGPoint(x: 42, y: 98), control: CGPoint(x: 80, y: 88))
        front.closeSubpath()
        ctx.fill(front, with: .color(Color(cqHex: 0x0F151C)))
        ctx.stroke(front, with: .color(edge), lineWidth: 1.5)

        var rear = Path()
        rear.move(to: CGPoint(x: 40, y: 210))
        rear.addQuadCurve(to: CGPoint(x: 120, y: 210), control: CGPoint(x: 80, y: 222))
        rear.addLine(to: CGPoint(x: 122, y: 236))
        rear.addQuadCurve(to: CGPoint(x: 38, y: 236), control: CGPoint(x: 80, y: 248))
        rear.closeSubpath()
        ctx.fill(rear, with: .color(Color(cqHex: 0x0F151C)))
        ctx.stroke(rear, with: .color(edge), lineWidth: 1.5)

        let seat = Color(cqHex: 0x222D39)
        for r in [CGRect(x: 40, y: 112, width: 34, height: 44), CGRect(x: 86, y: 112, width: 34, height: 44),
                  CGRect(x: 40, y: 168, width: 80, height: 34)] {
            ctx.fill(Path(roundedRect: r, cornerRadius: 10), with: .color(seat))
        }
        for r in [CGRect(x: 18, y: 104, width: 5, height: 18), CGRect(x: 137, y: 104, width: 5, height: 18),
                  CGRect(x: 18, y: 176, width: 5, height: 16), CGRect(x: 137, y: 176, width: 5, height: 16)] {
            ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(CQ.amber))
        }
    }

    private func drawPoints(_ ctx: inout GraphicsContext) {
        let head = CGPoint(x: 57, y: 128)
        let glow = Gradient(colors: [CQ.accent.opacity(0.35), CQ.accent.opacity(0)])
        ctx.fill(Path(ellipseIn: CGRect(x: head.x - 46, y: head.y - 46, width: 92, height: 92)),
                 with: .radialGradient(glow, center: head, startRadius: 0, endRadius: 46))
        ctx.fill(Path(ellipseIn: CGRect(x: head.x - 9, y: head.y - 9, width: 18, height: 18)), with: .color(Color(cqHex: 0xC5D1DE)))
        ctx.stroke(Path(ellipseIn: CGRect(x: head.x - 26, y: head.y - 26, width: 52, height: 52)),
                   with: .color(CQ.accent.opacity(0.4)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))

        let n = slots
        for i in 0..<n {
            let a: Double = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
            let x: CGFloat = head.x + CGFloat(26 * cos(a))
            let y: CGFloat = head.y + CGFloat(26 * sin(a))
            if i < measured {
                ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), with: .color(CQ.accent))
            } else if i == measured {
                let ring = Path(ellipseIn: CGRect(x: x - 5.5, y: y - 5.5, width: 11, height: 11))
                ctx.fill(ring, with: .color(CQ.bg))
                ctx.stroke(ring, with: .color(CQ.accent), lineWidth: 2)
            }
        }
    }
}

/// Rutenett bak illustrasjoner.
struct CQGridBackground: View {
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x: CGFloat = 0
            while x <= size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += 60 }
            var y: CGFloat = 0
            while y <= size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y += 60 }
            ctx.stroke(p, with: .color(CQ.grid), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// Liten kurve som viser formen til ett EQ-bånd.
struct CQBandShape: View {
    let shape: [Double]
    var color: Color = CQ.accent

    var body: some View {
        Canvas { ctx, size in
            guard shape.count > 1 else { return }
            let peak: Double = max(shape.map { abs($0) }.max() ?? 1, 0.001)
            let w: Double = Double(size.width), h: Double = Double(size.height)
            var base = Path()
            base.move(to: CGPoint(x: 0, y: h - 3)); base.addLine(to: CGPoint(x: w, y: h - 3))
            ctx.stroke(base, with: .color(CQ.line), lineWidth: 1)
            var p = Path()
            let n: Int = shape.count
            for i in 0..<n {
                let x: Double = Double(i) / Double(n - 1) * w
                let y: Double = (h - 3) - abs(shape[i]) / peak * (h - 6)
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(p, with: .color(color), lineWidth: 2)
        }
        .accessibilityHidden(true)
    }
}
