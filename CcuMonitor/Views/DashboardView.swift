import SwiftUI
import UIKit

struct DashboardView: View {
    @EnvironmentObject var m: CcuManager
    @AppStorage(Prefs.throttleFull) private var throttleFull = 0.0
    @AppStorage(Prefs.leanOn) private var leanOn = true
    @State private var sweep = 0

    var body: some View {
        let v = m.latest
        let fresh = m.isFresh
        let running = fresh && m.warmUp.stage != .off
        VStack(spacing: 12) {
            if m.phase == .stopped || m.phase == .unauthorized {
                StartBanner()
            }
            Card(padding: 8) {
                TachometerView(rpm: v.engineRpm, speed: v.speedKmh, gear: v.gear ?? (fresh ? m.gear.gear : nil),
                               limit: running ? m.warmUp.rpmCap : nil, sweepTrigger: sweep)
            }
            HStack(spacing: 12) {
                Card(padding: 6) { VoltGauge(v: v) }
                Card(padding: 6) { CoolantGauge(v: v) }
            }
            WarmUpCard(compact: false)
            ThrottleCard(v: v, full: throttleFull)
            HStack(alignment: .top, spacing: 12) {
                Card(padding: 14) {
                    LeanGauge(lean: leanOn && fresh ? m.lean.lean : nil,
                              maxLeft: m.lean.tripMaxLeft, maxRight: m.lean.tripMaxRight)
                }
                Card(padding: 14) { TripNowCard() }
            }
        }
        .onChange(of: m.phase) { old, new in
            if new == .receiving && old != .receiving { sweep += 1 }
        }
    }
}

struct StartBanner: View {
    @EnvironmentObject var m: CcuManager

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(m.phase == .unauthorized
                 ? "需要藍牙權限才能讀取 CCU。到「設定 → CCU 監控」打開藍牙。"
                 : "先打開 YamahaMotorOn 連上車，再按「開始監控」。\n之後切到背景也會繼續，不會搶連線。")
                .font(.system(size: 14)).foregroundColor(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            if m.phase == .unauthorized {
                Button("打開設定") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(PillButtonStyle(primary: true))
            } else {
                Button("開始監控") { m.start() }.buttonStyle(PillButtonStyle(primary: true))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(hex: 0x14202E)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.accent, lineWidth: 1))
    }
}

struct VoltGauge: View {
    var v: VehicleData

    var body: some View {
        let running = v.isRunning
        let volts = v.batteryVolts
        MiniGauge(title: "電瓶電壓", unit: "V", min: 10, max: 16, value: volts, format: "%.1f",
                  caption: volts == nil ? "" : running ? "充電中" : "未發動",
                  color: volts.map { VoltGauge.color($0, running: running) } ?? Palette.faint)
    }

    static func color(_ volts: Double, running: Bool) -> Color {
        if running { return volts < 12.8 || volts > 15.3 ? Palette.bad : volts < 13.3 ? Palette.warn : Palette.good }
        return volts < 11.9 ? Palette.bad : volts < 12.3 ? Palette.warn : Palette.good
    }
}

struct CoolantGauge: View {
    var v: VehicleData

    var body: some View {
        let c = v.coolantC
        let caption = c.map { $0 >= 105 ? "過熱" : $0 >= 100 ? "偏高" : $0 < 60 ? "暖車中" : "正常" } ?? ""
        let color = c.map { $0 >= 105 ? Palette.bad : $0 >= 100 ? Palette.warn : $0 < 60 ? Palette.cyan : Palette.good }
            ?? Palette.faint
        MiniGauge(title: "水溫", unit: "°C", min: 40, max: 120, value: c.map { Double($0) }, format: "%.0f",
                  caption: caption, color: color)
    }
}

/// Engine-protection warm-up state (see WarmUpTracker).
struct WarmUpCard: View {
    @EnvironmentObject var m: CcuManager
    var compact: Bool

    var body: some View {
        let w = m.warmUp
        let now = Mono.nowMs()
        let running = m.isFresh && w.stage != .off
        let showDone = w.stage == .ready && w.readyAt > 0
            && now - w.readyAt < 10_000 && !(w.hotRestart && !w.instantReady)
        if running && (w.stage != .ready || showDone) {
            let rpm = m.latest.engineRpm ?? 0
            let cap = w.rpmCap
            let overRev = cap.map { rpm > $0 } ?? false
            let capText = cap.map { Fmt.thousands($0) + " rpm" } ?? ""
            let est = w.secondsToReady(now: now)
            let h = headline(w, est: est, capText: capText, now: now)
            Card(padding: compact ? 12 : 16) {
                HStack {
                    SectionLabel(text: "暖車（保護引擎）")
                    Spacer()
                    Text(h.value).number(18, h.color)
                }
                Bar(value: w.progress, colors: [Palette.cyan, Palette.good])
                    .padding(.vertical, 10)
                Text(compact ? h.line : h.line + "\n" + line2(w, rpm: rpm, now: now))
                    .font(.system(size: 13))
                    .foregroundColor(overRev ? Palette.warn : Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func headline(_ w: WarmUpTracker, est: Int, capText: String, now: Int64)
        -> (value: String, color: Color, line: String) {
        switch w.stage {
        case .startWait:
            return ("等 \(w.secondsToGo(now: now)) 秒", Palette.warn, "剛發動：等怠速降下來或 30 秒就能走")
        case .warming:
            return (est < 0 ? "估算中…" : "約 " + Fmt.clock(est), est < 0 ? Palette.dim : Palette.text,
                    "邊騎邊暖，先別超過 " + capText)
        case .soaking:
            return ("約 " + Fmt.clock(est), Palette.text, "水溫到了，等機油熱透：上限 " + capText)
        default:
            if w.instantReady {
                let stop = w.offMinutes >= 0 ? String(format: "才停 %.0f 分鐘，", w.offMinutes) : ""
                return ("可以正常催 ✓", Palette.good, stop + "引擎還是熱的，不用再暖車")
            }
            return ("可以正常催 ✓", Palette.good, "暖車完成，可以用到斷油轉速")
        }
    }

    private func line2(_ w: WarmUpTracker, rpm: Int, now: Int64) -> String {
        var s = "水溫 \(w.coolant)°C"
        switch w.stage {
        case .soaking:
            s += " · 機油再騎 " + Fmt.clock(Int(max(0, w.soakTarget - w.soakSeconds))) + "（怠速只算三成）"
        case .warming where w.risePerMin > 0.2:
            s += String(format: " · 每分鐘 +%.1f°C", w.risePerMin)
        case .startWait:
            s += " · 怠速 " + Fmt.thousands(rpm) + " rpm"
        default:
            break
        }
        let total = (w.stage == .ready ? w.readyAt : now) - w.engineStartAt
        if !w.instantReady { s += " · 已暖 " + Fmt.clock(Int(total / 1000)) }
        if w.startCredit >= 0.1 && !w.instantReady {
            s += String(format: "\n發動時 %d°C，引擎還有餘溫，已少算 %.0f%%", w.startCoolant, w.startCredit * 100)
        }
        return s
    }
}

struct ThrottleCard: View {
    @EnvironmentObject var m: CcuManager
    var v: VehicleData
    var full: Double

    var body: some View {
        let fresh = m.isFresh
        let pct: Double? = v.throttlePercent.map { max(0, min(100, full > 0 ? $0 / full * 100 : $0)) }
        let load: Double? = fresh ? v.engineLoadPct : nil
        let state = fresh ? m.drive.current : nil
        Card(padding: 16) {
            HStack {
                SectionLabel(text: "動力")
                Spacer()
                if let state {
                    let c = ThrottleCard.stateColor(state)
                    Text(state.symbol + "  " + state.label).font(.system(size: 12, weight: .bold))
                        .foregroundColor(c)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(c.opacity(0.15)))
                        .overlay(Capsule().stroke(c, lineWidth: 1))
                        .animation(.easeOut(duration: 0.2), value: state)
                }
            }
            meterRow("油門", pct, [Palette.accent, Palette.cyan]).padding(.top, 12)
            meterRow("引擎負荷", load, [Palette.cyan, Palette.warn]).padding(.top, 10)
            let econ = econText(fresh)
            if !econ.isEmpty {
                Text(econ).font(.system(size: 12)).foregroundColor(Palette.dim).padding(.top, 10)
            }
        }
    }

    private func meterRow(_ label: String, _ value: Double?, _ colors: [Color]) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 13)).foregroundColor(Palette.dim).frame(width: 64, alignment: .leading)
            Bar(value: (value ?? 0) / 100, colors: colors, height: 10)
                .animation(.easeOut(duration: 0.15), value: value)
            Text(value.map { String(format: "%.0f%%", $0) } ?? "—").number(15, value == nil ? Palette.faint : Palette.text)
                .frame(width: 52, alignment: .trailing)
        }
    }

    private func econText(_ fresh: Bool) -> String {
        guard fresh else { return "" }
        var parts: [String] = []
        if let speed = v.speedKmh, speed >= 5, let f = v.fuelMlPerSec {
            let lPerH = f * m.store.fuelFactor * 3.6
            parts.append(lPerH < 0.02 ? "即時油耗：斷油中" : String(format: "即時油耗 %.0f km/L", min(99, Double(speed) / lPerH)))
        } else if let f = v.fuelMlPerSec, v.isRunning {
            parts.append(String(format: "怠速耗油 %.2f L/h", f * m.store.fuelFactor * 3.6))
        }
        if let g = m.gear.gear { parts.append("\(g) 檔（推算）") }
        return parts.joined(separator: "  ·  ")
    }

    static func stateColor(_ s: DriveState.Kind) -> Color {
        switch s {
        case .idle: return Palette.dim
        case .light, .cruise: return Palette.good
        case .accel, .rich: return Palette.warn
        case .full: return Color(hex: 0xFF7A45)
        case .highRpm: return Palette.bad
        case .fuelCut, .warmRich: return Palette.cyan
        }
    }
}

struct TripNowCard: View {
    @EnvironmentObject var m: CcuManager

    var body: some View {
        let t = m.trip
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: "本趟")
            if t.active {
                Text(String(format: "%.1f km", t.liveDistanceKm)).number(26).padding(.top, 2)
                Text("騎乘 " + Fmt.clock(t.liveMovingSec)).font(.system(size: 12)).foregroundColor(Palette.dim)
                let l = t.trip.fuelMl * m.store.fuelFactor / 1000
                let d = t.liveDistanceKm
                Text(l > 0.02 && d > 0.3 ? String(format: "%.1f km/L", d / l) : "油耗計算中")
                    .font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.cyan)
            } else {
                Text("—").number(26, Palette.faint).padding(.top, 2)
                Text("發動後開始記錄").font(.system(size: 12)).foregroundColor(Palette.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Landscape: big tach on the left, the essentials on the right.
struct RidingView: View {
    @EnvironmentObject var m: CcuManager
    @AppStorage(Prefs.throttleFull) private var throttleFull = 0.0

    var body: some View {
        let v = m.latest
        let running = m.isFresh && m.warmUp.stage != .off
        HStack(spacing: 16) {
            TachometerView(rpm: v.engineRpm, speed: v.speedKmh, gear: v.gear ?? (m.isFresh ? m.gear.gear : nil),
                           limit: running ? m.warmUp.rpmCap : nil)
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Card(padding: 4) { VoltGauge(v: v) }
                    Card(padding: 4) { CoolantGauge(v: v) }
                }
                WarmUpCard(compact: true)
                ThrottleCard(v: v, full: throttleFull)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: 360)
        }
        .padding(12)
    }
}
