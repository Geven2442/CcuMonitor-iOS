import SwiftUI
import Charts

/// Full detail of one trip: headline numbers, timelines, how the time was spent, engine, lean, fuel, battery.
struct TripDetailView: View {
    var t: Trip
    var factor: Double
    var onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private static let dayFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.dateFormat = "M 月 d 日（EEE）"
        return f
    }()

    private static let hmFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("‹ 返回") { dismiss() }
                    .foregroundColor(Palette.cyan)
                    .frame(width: 80, alignment: .leading)
                Spacer()
                Text("行程詳情").font(.system(size: 17, weight: .bold)).foregroundColor(Palette.text)
                Spacer()
                Color.clear.frame(width: 80, height: 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    hero
                    if !t.hasDetail {
                        Text("這趟是舊版記錄的，只有基本數字。之後的行程會有時間軸、轉速和壓車分布。")
                            .font(.system(size: 12)).foregroundColor(Palette.dim)
                    }
                    if (t.serSpeed ?? []).count >= 2 { timelines }
                    if t.hasDetail { distribution }
                    riding
                    engine
                    fuelBattery
                    Button("刪除這趟") { confirmDelete = true }
                        .foregroundColor(Palette.bad)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.button))
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .confirmationDialog("刪除這趟行程？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) { onDelete() }
        }
    }

    // MARK: sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(TripDetailView.dayFmt.string(from: t.startWall))
                .font(.system(size: 22, weight: .bold)).foregroundColor(Palette.text)
            Text(TripDetailView.hmFmt.string(from: t.startWall) + " – " + TripDetailView.hmFmt.string(from: t.endWall)
                 + " · 共 " + Fmt.clock(t.durationSec))
                .font(.system(size: 13)).foregroundColor(Palette.dim)
        }
    }

    private var hero: some View {
        let avg = t.avgSpeed
        let kpl = t.kmPerL(factor: factor)
        return Card {
            HStack {
                stat(String(format: "%.1f", t.distanceKm), "公里")
                stat(t.movingSec > 0 ? Fmt.clock(t.movingSec) : "—", "騎乘時間")
                stat(avg > 0 ? String(format: "%.0f", avg) : "—", "均速 km/h")
                stat(kpl > 0 ? String(format: "%.1f", kpl) : "—", "km/L")
            }
        }
    }

    private var timelines: some View {
        let step = Double(t.seriesStepSec ?? 10) / 60
        let speed = t.serSpeed ?? []
        let rpm = t.serRpm ?? []
        let cool = t.serCool ?? []
        let lean = t.serLean ?? []
        let topSpeed = Double(max(60, ((t.maxSpeed + 19) / 20) * 20))
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "時間軸")
            Card {
                legend([(Palette.cyan, "速度 km/h"), (Palette.warn, "轉速（右軸 0–12k）")])
                Chart {
                    ForEach(speed.indices, id: \.self) { i in
                        AreaMark(x: .value("分", Double(i) * step), y: .value("km/h", speed[i]))
                            .foregroundStyle(LinearGradient(colors: [Palette.cyan.opacity(0.4), Palette.cyan.opacity(0.03)],
                                                            startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("分", Double(i) * step), y: .value("km/h", speed[i]),
                                 series: .value("s", "speed"))
                            .foregroundStyle(Palette.cyan)
                    }
                    ForEach(rpm.indices, id: \.self) { i in
                        LineMark(x: .value("分", Double(i) * step),
                                 y: .value("rpm", Double(rpm[i]) / 12000 * topSpeed),
                                 series: .value("s", "rpm"))
                            .foregroundStyle(Palette.warn)
                            .lineStyle(StrokeStyle(lineWidth: 1.2))
                    }
                }
                .chartYScale(domain: 0...topSpeed)
                .chartXAxisLabel("分鐘")
                .frame(height: 140)
                .padding(.top, 6)

                if lean.contains(where: { $0 > 2 }) {
                    legend([(Palette.good, "壓車角度（每段最大）"), (Palette.warn, "30° 以上")]).padding(.top, 14)
                    Chart {
                        ForEach(lean.indices, id: \.self) { i in
                            BarMark(x: .value("分", Double(i) * step), y: .value("°", lean[i]))
                                .foregroundStyle(lean[i] >= 30 ? Palette.warn : Palette.good)
                        }
                    }
                    .chartYScale(domain: 0...50)
                    .frame(height: 90)
                    .padding(.top, 6)
                }

                legend([(Palette.bad, "水溫 °C")]).padding(.top, 14)
                Chart {
                    ForEach(cool.indices, id: \.self) { i in
                        LineMark(x: .value("分", Double(i) * step), y: .value("°C", cool[i]))
                            .foregroundStyle(Palette.bad)
                    }
                }
                .chartYScale(domain: Double(max(0, ((cool.filter { $0 > 0 }.min() ?? 20) / 10) * 10))...110)
                .frame(height: 90)
                .padding(.top, 6)
            }
        }
    }

    private var distribution: some View {
        let speed = [t.idleSec ?? 0] + (t.speedBands ?? [])
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "時間分布")
            Card {
                Text("車速").font(.system(size: 13, weight: .bold)).foregroundColor(Palette.dim)
                bands(["停車怠速", "30 以下", "30–60", "60–90", "90 以上"], speed,
                      [Palette.faint, Palette.good, Palette.cyan, Palette.accent, Palette.warn])
                Text("轉速").font(.system(size: 13, weight: .bold)).foregroundColor(Palette.dim).padding(.top, 14)
                bands(["4,000 以下", "4–7k", "7–10k", "10k 以上"], t.rpmBands ?? [],
                      [Palette.good, Palette.cyan, Palette.warn, Palette.bad])
                if (t.leanBands ?? []).reduce(0, +) > 0 {
                    Text("壓車（車速 15 km/h 以上）").font(.system(size: 13, weight: .bold))
                        .foregroundColor(Palette.dim).padding(.top, 14)
                    bands(["10° 以下", "10–20°", "20–30°", "30–40°", "40° 以上"], t.leanBands ?? [],
                          [Palette.faint, Palette.good, Palette.cyan, Palette.warn, Palette.bad])
                }
            }
        }
    }

    private var riding: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "騎乘")
            Card {
                kv("極速", "\(t.maxSpeed) km/h")
                if t.best060 > 0 { kv("最佳 0–60", String(format: "%.1f 秒", t.best060)) }
                if t.maxLeanLeft > 1 || t.maxLeanRight > 1 {
                    kv("最大壓車", String(format: "左 %.0f° · 右 %.0f°", t.maxLeanLeft, t.maxLeanRight))
                }
                if let c = t.corners { kv("過彎（超過 15°）", "\(c) 次") }
                if let i = t.idleSec { kv("停車怠速", Fmt.clock(i)) }
                if t.startOdo > 0 && t.endOdo > 0 {
                    kv("里程表", Fmt.thousands(Int(t.startOdo)) + " → " + Fmt.thousands(Int(t.endOdo)) + " km")
                }
            }
        }
    }

    private var engine: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "引擎")
            Card {
                kv("最高轉速", Fmt.thousands(t.maxRpm) + " rpm")
                if let a = t.avgRpm { kv("平均轉速", Fmt.thousands(Int(a.rounded())) + " rpm") }
                if let h = t.highRpmSec { kv("10,000 rpm 以上", Fmt.clock(h)) }
                if let f = t.fullThrottleSec { kv("全力加速", Fmt.clock(f)) }
                if let c = t.fuelCutSec { kv("斷油滑行（不耗油）", Fmt.clock(c)) }
                if t.maxCoolant > 0 {
                    kv("水溫", String(format: "最高 %.0f°C", t.maxCoolant)
                       + (t.avgCoolant.map { String(format: " · 平均 %.0f°C", $0) } ?? ""))
                }
                if t.warmSec > 0 { kv("暖車", Fmt.clock(t.warmSec)) }
            }
        }
    }

    private var fuelBattery: some View {
        let litres = t.fuelMl * factor / 1000
        let kpl = t.kmPerL(factor: factor)
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: "油耗與電瓶")
            Card {
                if litres > 0.01 { kv("用油", String(format: "%.2f L", litres)) }
                if kpl > 0 { kv("油耗", String(format: "%.1f km/L", kpl)) }
                if t.restVolts > 0 { kv("發動前電壓", String(format: "%.2f V", t.restVolts)) }
                if t.crankMinVolts > 0 { kv("發動瞬間最低", String(format: "%.2f V", t.crankMinVolts)) }
                if t.chargeVolts > 0 { kv("充電電壓", String(format: "%.2f V", t.chargeVolts)) }
                if litres <= 0.01 && t.restVolts <= 0 && t.chargeVolts <= 0 {
                    Text("這趟沒有油耗或電壓資料").font(.system(size: 13)).foregroundColor(Palette.dim)
                }
            }
        }
    }

    // MARK: pieces

    private func bands(_ names: [String], _ secs: [Int], _ colors: [Color]) -> some View {
        let total = max(1, secs.reduce(0, +))
        let top = max(1, secs.max() ?? 1)
        return VStack(spacing: 7) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                let s = i < secs.count ? secs[i] : 0
                HStack(spacing: 8) {
                    Text(name).font(.system(size: 12)).foregroundColor(Palette.text)
                        .frame(width: 74, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4).fill(Palette.track)
                            RoundedRectangle(cornerRadius: 4).fill(colors[i % colors.count])
                                .frame(width: s > 0 ? max(4, geo.size.width * CGFloat(s) / CGFloat(top)) : 0)
                        }
                    }
                    .frame(height: 8)
                    Text(s > 0 ? Fmt.clock(s) + "  \(s * 100 / total)%" : "—")
                        .font(.system(size: 12)).monospacedDigit().foregroundColor(Palette.dim)
                        .frame(width: 84, alignment: .trailing)
                }
            }
        }
        .padding(.top, 4)
    }

    private func legend(_ items: [(Color, String)]) -> some View {
        HStack(spacing: 14) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(it.0).frame(width: 10, height: 4)
                    Text(it.1).font(.system(size: 12)).foregroundColor(Palette.dim)
                }
            }
        }
    }

    private func kv(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(.system(size: 14)).foregroundColor(Palette.dim)
            Spacer()
            Text(v).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundColor(Palette.text)
        }
        .padding(.vertical, 5)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).number(20)
            Text(label).font(.system(size: 11)).foregroundColor(Palette.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
