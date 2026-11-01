import SwiftUI

// MARK: - Tachometer

/// Round tachometer: 270° arc from 0 to 13,000 rpm with a red zone from 11,000, speed in the middle,
/// and the warm-up ceiling drawn as an amber band (a variable redline).
struct TachometerView: View {
    var rpm: Int?
    var speed: Int?
    var gear: Int?
    var limit: Int?
    /// Change this value to play the start-up needle sweep.
    var sweepTrigger: Int = 0

    @State private var shown: Double = 0
    @State private var sweeping = false

    var body: some View {
        TachFace(rpm: shown, rawRpm: rpm, speed: speed, gear: gear, limit: limit)
            .aspectRatio(1 / 0.86, contentMode: .fit)
            .onAppear { shown = Double(rpm ?? 0) }
            .onChange(of: rpm) { _, new in
                guard !sweeping else { return }
                withAnimation(.easeOut(duration: 0.18)) { shown = Double(new ?? 0) }
            }
            .onChange(of: sweepTrigger) { _, _ in sweep() }
    }

    private func sweep() {
        sweeping = true
        withAnimation(.easeOut(duration: 0.65)) { shown = TachFace.maxRpm }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation(.easeInOut(duration: 0.7)) { shown = Double(rpm ?? 0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { sweeping = false }
        }
    }
}

private struct TachFace: View, Animatable {
    static let maxRpm = 13000.0
    static let redline = 11000.0
    static let start = 135.0
    static let sweepDeg = 270.0
    static let vvaRpm = 7400

    var rpm: Double
    var rawRpm: Int?
    var speed: Int?
    var gear: Int?
    var limit: Int?

    var animatableData: Double {
        get { rpm }
        set { rpm = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let base = min(size.width, size.height / 0.86)
            let stroke = base * 0.055
            let pad = stroke + base * 0.04
            let r = (base - pad * 2) / 2
            let c = CGPoint(x: size.width / 2, y: (size.height - base * 0.86) / 2 + pad + r)
            let outerR = r + stroke * 0.95

            func arc(_ radius: CGFloat, _ from: Double, _ deg: Double) -> Path {
                var p = Path()
                p.addArc(center: c, radius: radius, startAngle: .degrees(from), endAngle: .degrees(from + deg),
                         clockwise: false)
                return p
            }
            func point(_ radius: CGFloat, _ deg: Double) -> CGPoint {
                let a = CGFloat(deg * .pi / 180)
                return CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a))
            }
            func angle(_ value: Double) -> Double { TachFace.start + TachFace.sweepDeg * value / TachFace.maxRpm }

            // track + red zone + warm-up band
            ctx.stroke(arc(r, TachFace.start, TachFace.sweepDeg), with: .color(Palette.track),
                       style: StrokeStyle(lineWidth: stroke, lineCap: .round))
            let redStart = angle(TachFace.redline)
            ctx.stroke(arc(outerR, redStart, TachFace.start + TachFace.sweepDeg - redStart), with: .color(Palette.bad),
                       style: StrokeStyle(lineWidth: stroke * 0.22))
            if let limit, Double(limit) < TachFace.redline {
                let ls = angle(Double(limit))
                ctx.stroke(arc(outerR, ls, redStart - ls), with: .color(Palette.warn),
                           style: StrokeStyle(lineWidth: stroke * 0.22))
            }

            // progress with glow
            let shown = max(0, min(TachFace.maxRpm, rpm))
            let sweep = TachFace.sweepDeg * shown / TachFace.maxRpm
            let shift = shown >= TachFace.redline || (limit.map { shown > Double($0) } ?? false)
            if sweep > 0.5 {
                let path = arc(r, TachFace.start, sweep)
                ctx.drawLayer { g in
                    g.addFilter(.blur(radius: stroke * 0.8))
                    g.stroke(path, with: .color((shift ? Palette.bad : Palette.accent).opacity(shift ? 0.6 : 0.35)),
                             style: StrokeStyle(lineWidth: stroke * 1.6, lineCap: .round))
                }
                let gradient = Gradient(stops: [
                    .init(color: Palette.accent, location: 0), .init(color: Palette.accent, location: 0.15),
                    .init(color: Palette.cyan, location: 0.48), .init(color: Palette.warn, location: 0.64),
                    .init(color: Palette.bad, location: 0.75), .init(color: Palette.bad, location: 0.86),
                    .init(color: Palette.accent, location: 1)
                ])
                ctx.stroke(path, with: .conicGradient(gradient, center: c, angle: .degrees(TachFace.start)),
                           style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                let tip = point(r, TachFace.start + sweep)
                let d = stroke * 0.56
                ctx.fill(Path(ellipseIn: CGRect(x: tip.x - d / 2, y: tip.y - d / 2, width: d, height: d)),
                         with: .color(Palette.text))
            }

            // ticks every 500 rpm, labels every 1000
            let inner = r - stroke * 0.9
            let labelSize = base * 0.045
            for i in 0...26 {
                let value = Double(i) * 500
                let major = i % 2 == 0
                let a = angle(value)
                let len = major ? r * 0.075 : r * 0.04
                let lit = value <= shown && shown > 0
                let baseColor = value >= TachFace.redline ? Palette.bad : Palette.faint
                var tick = Path()
                tick.move(to: point(inner, a))
                tick.addLine(to: point(inner - len, a))
                ctx.stroke(tick, with: .color(lit ? Palette.text : baseColor),
                           style: StrokeStyle(lineWidth: major ? r * 0.018 : r * 0.01, lineCap: .round))
                if major {
                    let lr = inner - len - labelSize * 0.95
                    let color = value >= TachFace.redline ? Palette.bad : (lit ? Palette.text : Palette.dim)
                    ctx.draw(Text("\(i / 2)").font(.system(size: labelSize, weight: .bold, design: .rounded))
                        .foregroundColor(color), at: point(lr, a), anchor: .center)
                }
            }

            // centre: rpm, speed, unit, gear
            let speedSize = base * 0.25
            let rpmText = rawRpm.map { Fmt.thousands($0) + " rpm" } ?? "— rpm"
            ctx.draw(Text(rpmText).font(.system(size: base * 0.06, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundColor(shift ? Palette.bad : Palette.cyan),
                     at: CGPoint(x: c.x, y: c.y - speedSize * 0.85), anchor: .center)
            ctx.draw(Text(speed.map { "\($0)" } ?? "—").font(.system(size: speedSize, weight: .bold, design: .rounded))
                .monospacedDigit().foregroundColor(Palette.text), at: c, anchor: .center)
            ctx.draw(Text("KM/H").font(.system(size: base * 0.04)).kerning(2).foregroundColor(Palette.dim),
                     at: CGPoint(x: c.x, y: c.y + speedSize * 0.62), anchor: .center)
            // bottom row: [gear] [VVA], centred together
            let showGear = gear.map { $0 >= 0 && $0 <= 6 } ?? false
            let showVva = (rawRpm ?? 0) > 300
            let gy = c.y + r * 0.6
            if showVva {
                // MT-15 / R15 VVA: the high-lift intake cam takes over at about 7,400 rpm.
                let on = (rawRpm ?? 0) >= TachFace.vvaRpm
                let h = base * 0.09
                let w = h * 2.1
                let vx = showGear ? c.x + r * 0.2 : c.x
                let box = CGRect(x: vx - w / 2, y: gy - h / 2, width: w, height: h)
                let shape = Path(roundedRect: box, cornerRadius: h * 0.32)
                if on {
                    ctx.fill(shape, with: .color(Palette.warn))
                } else {
                    ctx.stroke(shape, with: .color(Palette.faint), lineWidth: h * 0.07)
                }
                ctx.draw(Text("VVA").font(.system(size: h * 0.55, weight: .heavy, design: .rounded))
                    .foregroundColor(on ? Color(hex: 0x1A1200) : Palette.faint),
                         at: CGPoint(x: vx, y: gy), anchor: .center)
            }
            if let gear, showGear {
                // gear in a small badge under the speed
                let size = base * 0.1
                let gx = showVva ? c.x - r * 0.2 : c.x
                let box = CGRect(x: gx - size * 0.62, y: gy - size * 0.62, width: size * 1.24, height: size * 1.24)
                ctx.fill(Path(roundedRect: box, cornerRadius: size * 0.28), with: .color(Palette.cardStroke))
                ctx.draw(Text(gear == 0 ? "N" : "\(gear)").font(.system(size: size, weight: .bold, design: .rounded))
                    .foregroundColor(gear == 0 ? Palette.good : Palette.text),
                         at: CGPoint(x: gx, y: gy), anchor: .center)
            } else if !showVva {
                ctx.draw(Text("× 1000 r/min").font(.system(size: base * 0.035)).foregroundColor(Palette.faint),
                         at: CGPoint(x: c.x, y: c.y + r * 0.56), anchor: .center)
            }
        }
    }
}

// MARK: - Small round gauge (voltage, coolant)

struct MiniGauge: View {
    var title: String
    var unit: String
    var min: Double
    var max: Double
    var value: Double?
    var format: String
    var caption: String
    var color: Color

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Palette.track, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(135))
                if let value {
                    Circle().trim(from: 0, to: 0.75 * fraction(value))
                        .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(135))
                        .shadow(color: color.opacity(0.5), radius: 6)
                        .animation(.easeOut(duration: 0.3), value: value)
                }
                VStack(spacing: 0) {
                    Text(value.map { String(format: format, $0) } ?? "—").number(26, value == nil ? Palette.faint : Palette.text)
                    Text(unit).font(.system(size: 12)).foregroundColor(Palette.dim)
                }
            }
            .frame(width: 112, height: 112)
            Text(title).font(.system(size: 13)).foregroundColor(Palette.dim)
            Text(caption).font(.system(size: 12, weight: .semibold)).foregroundColor(color)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity)
    }

    private func fraction(_ v: Double) -> Double {
        return Swift.max(0, Swift.min(1, (v - min) / (max - min)))
    }
}

// MARK: - Lean angle

struct LeanGauge: View {
    var lean: Double?
    var maxLeft: Double
    var maxRight: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: "壓車角度")
            ZStack {
                Canvas { ctx, size in
                    LeanGauge.draw(ctx, size, lean: lean, maxLeft: maxLeft, maxRight: maxRight)
                }
                .frame(height: 104)
            }
            Text(leanText)
                .number(20, lean == nil ? Palette.faint : Palette.text)
        }
    }
}

extension LeanGauge {
    /// Zone edges (°) and colours: easy, sporty, hard, at the limit of street tyres.
    static let edges: [Double] = [0, 20, 35, 45, 60]
    static let zones: [Color] = [Palette.good, Palette.cyan, Palette.warn, Palette.bad]

    static func zoneColor(_ deg: Double) -> Color {
        let a = abs(deg)
        for i in stride(from: zones.count - 1, through: 0, by: -1) where a >= edges[i] { return zones[i] }
        return zones[0]
    }

    /// Half dial with coloured zones, a lit arc for the current lean, labelled ticks, this ride's maximum
    /// each side, and a rear-view bike tilting about its tyre's contact point.
    static func draw(_ ctx: GraphicsContext, _ size: CGSize, lean: Double?, maxLeft: Double, maxRight: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height * 0.94)
        let r = Swift.min(size.width / 2 * 0.86, size.height * 0.86)
        let w = r * 0.08
        func arc(_ from: Double, _ span: Double) -> Path {
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: .degrees(270 + from), endAngle: .degrees(270 + from + span),
                     clockwise: span < 0)
            return p
        }
        func pt(_ radius: CGFloat, _ deg: Double) -> CGPoint {
            let a = CGFloat((270 + deg) * .pi / 180)
            return CGPoint(x: c.x + radius * cos(a), y: c.y + radius * sin(a))
        }
        ctx.stroke(arc(-60, 120), with: .color(Palette.track), lineWidth: w)
        for i in 0..<zones.count {
            let span = edges[i + 1] - edges[i]
            ctx.stroke(arc(edges[i], span), with: .color(zones[i].opacity(0.22)), lineWidth: w)
            ctx.stroke(arc(-edges[i], -span), with: .color(zones[i].opacity(0.22)), lineWidth: w)
        }
        if let lean, abs(lean) > 0.5 {
            let l = Swift.max(-60, Swift.min(60, lean))
            ctx.stroke(arc(0, l), with: .color(zoneColor(l)), style: StrokeStyle(lineWidth: w, lineCap: .round))
        }
        let ringIn = r - w / 2
        for d in stride(from: -60, through: 60, by: 5) {
            let major = d % 15 == 0
            var t = Path()
            t.move(to: pt(ringIn - (major ? r * 0.10 : r * 0.05), Double(d)))
            t.addLine(to: pt(ringIn, Double(d)))
            ctx.stroke(t, with: .color(major ? zoneColor(Double(d)).opacity(0.8) : Palette.faint),
                       lineWidth: major ? r * 0.022 : r * 0.012)
            if major && abs(d) >= 30 && abs(d) < 60 {
                ctx.draw(Text("\(abs(d))").font(.system(size: r * 0.10)).foregroundColor(Palette.dim),
                         at: pt(ringIn - r * 0.20, Double(d)), anchor: .center)
            }
        }
        func maxMark(_ deg: Double) {
            let d = Swift.max(-60, Swift.min(60, deg))
            let a = CGFloat((270 + d) * .pi / 180)
            let s = r * 0.06
            let out = r + w * 0.6 + s
            let px = -sin(a), py = cos(a)
            var p = Path()
            p.move(to: pt(r + w * 0.1, d))
            p.addLine(to: CGPoint(x: c.x + out * cos(a) + px * s, y: c.y + out * sin(a) + py * s))
            p.addLine(to: CGPoint(x: c.x + out * cos(a) - px * s, y: c.y + out * sin(a) - py * s))
            p.closeSubpath()
            ctx.fill(p, with: .color(Palette.warn))
        }
        if maxLeft > 1 { maxMark(-maxLeft) }
        if maxRight > 1 { maxMark(maxRight) }

        // ground + bike seen from behind
        var ground = Path()
        ground.move(to: CGPoint(x: c.x - r * 0.42, y: c.y))
        ground.addLine(to: CGPoint(x: c.x + r * 0.42, y: c.y))
        ctx.stroke(ground, with: .color(Palette.faint), lineWidth: r * 0.02)
        var b = ctx
        b.translateBy(x: c.x, y: c.y)
        b.rotate(by: .degrees(lean ?? 0))
        let u = r * 0.034
        let live = lean != nil
        let body = live ? Palette.text : Palette.faint
        b.fill(Path(roundedRect: CGRect(x: -u * 0.9, y: -u * 3.4, width: u * 1.8, height: u * 3.4), cornerRadius: u * 0.9),
               with: .color(live ? Color(hex: 0x5A6273) : Palette.track))
        var tail = Path()
        tail.move(to: CGPoint(x: -u * 1.3, y: -u * 3.0))
        tail.addLine(to: CGPoint(x: u * 1.3, y: -u * 3.0))
        tail.addLine(to: CGPoint(x: u * 2.0, y: -u * 6.2))
        tail.addLine(to: CGPoint(x: -u * 2.0, y: -u * 6.2))
        tail.closeSubpath()
        b.fill(tail, with: .color(body))
        b.fill(Path(roundedRect: CGRect(x: -u * 0.9, y: -u * 4.2, width: u * 1.8, height: u * 0.7), cornerRadius: u * 0.3),
               with: .color(live ? Palette.bad : Palette.faint))
        b.fill(Path(roundedRect: CGRect(x: -u * 4.2, y: -u * 7.6, width: u * 8.4, height: u * 0.7), cornerRadius: u * 0.35),
               with: .color(body))
        b.fill(Path(ellipseIn: CGRect(x: -u * 4.6, y: -u * 9.4, width: u * 1.2, height: u * 1.1)), with: .color(body))
        b.fill(Path(ellipseIn: CGRect(x: u * 3.4, y: -u * 9.4, width: u * 1.2, height: u * 1.1)), with: .color(body))

        // maxima in the corners
        ctx.draw(Text("左最大 " + String(format: "%.0f°", maxLeft)).font(.system(size: 11))
            .foregroundColor(maxLeft > 1 ? Palette.warn : Palette.faint),
                 at: CGPoint(x: 4, y: c.y), anchor: .bottomLeading)
        ctx.draw(Text("右最大 " + String(format: "%.0f°", maxRight)).font(.system(size: 11))
            .foregroundColor(maxRight > 1 ? Palette.warn : Palette.faint),
                 at: CGPoint(x: size.width - 4, y: c.y), anchor: .bottomTrailing)
    }

    var leanText: String {
        guard let l = lean else { return "—" }
        let side = l < -0.5 ? "左 " : l > 0.5 ? "右 " : ""
        return side + String(format: "%.0f°", abs(l))
    }
}

// MARK: - Sparkline

struct Sparkline: View {
    var values: [Double]
    var floor: Double
    var color: Color = Palette.cyan

    var body: some View {
        Canvas { ctx, size in
            guard values.count >= 2 else {
                ctx.draw(Text("至少要兩趟有記到發動電壓才畫得出趨勢").font(.system(size: 11)).foregroundColor(Palette.faint),
                         at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let lo = Swift.min(floor, values.min() ?? floor) - 0.2
            let hi = (values.max() ?? 13) + 0.2
            func pt(_ i: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1),
                        y: size.height * (1 - CGFloat((values[i] - lo) / (hi - lo))))
            }
            let fy = size.height * (1 - CGFloat((floor - lo) / (hi - lo)))
            var guide = Path()
            guide.move(to: CGPoint(x: 0, y: fy))
            guide.addLine(to: CGPoint(x: size.width, y: fy))
            ctx.stroke(guide, with: .color(Palette.bad.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            var line = Path()
            line.move(to: pt(0))
            for i in 1..<values.count { line.addLine(to: pt(i)) }
            ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            let last = pt(values.count - 1)
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7)), with: .color(color))
        }
        .frame(height: 54)
    }
}
