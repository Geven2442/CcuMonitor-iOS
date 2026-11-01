import SwiftUI

/// 車況: oil change, fuel, battery health, engine readings, faults.
struct VehicleView: View {
    @EnvironmentObject var m: CcuManager

    var body: some View {
        let _ = m.tripsVersion
        let trips = m.store.trips()
        VStack(spacing: 12) {
            OilCard()
            FuelCard(trips: trips)
            BatteryCard(trips: trips)
            EngineTiles(v: m.latest)
            O2Card(v: m.latest, running: m.isFresh && m.latest.isRunning, switches: m.o2Switches)
            TrimCard(v: m.latest)
            FaultCard(v: m.latest)
        }
    }
}

// MARK: - oil

private struct OilCard: View {
    @EnvironmentObject var m: CcuManager
    @State private var editing = false
    @State private var intervalText = ""
    @State private var lastText = ""

    var body: some View {
        let s = m.store
        let odo = m.latest.odometerKm
        let left = s.oilRemainingKm(odo: odo)
        let interval = s.oilIntervalKm
        Card {
            SectionLabel(text: "機油")
            if let left {
                let over = left <= 0
                Text(over ? String(format: "已超過 %.0f km", -left) : String(format: "還有 %.0f km", left))
                    .number(24, over ? Palette.bad : left <= 100 ? Palette.warn : Palette.text)
                    .padding(.top, 6)
                Bar(value: 1 - left / Double(interval), colors: oilColors(left))
                    .padding(.vertical, 10)
                Text(String(format: "上次 %.0f km 換油 · 每 %d km 換一次", s.oilLastKm, interval))
                    .font(.system(size: 13)).foregroundColor(Palette.dim)
            } else {
                Text(s.oilLastKm < 0 ? "尚未設定" : "等待里程資料").number(24, Palette.dim).padding(.top, 6)
                Text(s.oilLastKm < 0 ? "下次換完機油按「剛換機油」，或填入上次換油的里程" : "連上車後會依總里程計算")
                    .font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 6)
            }
            HStack(spacing: 10) {
                Button("剛換機油") {
                    if let odo {
                        m.store.oilLastKm = odo
                        m.storeChanged()
                    } else {
                        lastText = ""
                        intervalText = "\(interval)"
                        editing = true
                    }
                }
                .buttonStyle(PillButtonStyle(primary: true))
                Button("設定") {
                    intervalText = "\(interval)"
                    lastText = s.oilLastKm >= 0 ? String(format: "%.0f", s.oilLastKm) : ""
                    editing = true
                }
                .buttonStyle(PillButtonStyle())
            }
            .padding(.top, 12)
        }
        .alert("換油設定", isPresented: $editing) {
            TextField("上次換油的總里程（km）", text: $lastText).keyboardType(.decimalPad)
            TextField("換油間隔（km）", text: $intervalText).keyboardType(.numberPad)
            Button("儲存") {
                if let km = Double(lastText) { m.store.oilLastKm = km }
                if let n = Int(intervalText), n >= 300 { m.store.oilIntervalKm = n }
                m.storeChanged()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("沒連上車時按「剛換機油」，請填目前的總里程。")
        }
    }
}

private func oilColors(_ left: Double) -> [Color] {
    if left <= 0 { return [Palette.bad, Palette.bad] }
    if left <= 100 { return [Palette.warn, Palette.bad] }
    return [Palette.good, Palette.cyan]
}

// MARK: - fuel

private struct FuelCard: View {
    @EnvironmentObject var m: CcuManager
    var trips: [Trip]
    @State private var askFull = false
    @State private var askPartial = false
    @State private var askTank = false
    @State private var litres = ""

    var body: some View {
        let s = m.store
        let avg = averageKmPerL(trips, factor: s.fuelFactor)
        let odo = m.latest.odometerKm
        Card {
            SectionLabel(text: "油耗與油量")
            Text(avg > 0 ? String(format: "%.1f km/L", avg) : "累積中").number(24, avg > 0 ? Palette.text : Palette.dim)
                .padding(.top, 6)
            Text(avg > 0 ? "最近 10 趟平均" : "騎完幾趟後會算出平均油耗")
                .font(.system(size: 13)).foregroundColor(Palette.dim)
            if s.hasFillUp {
                let remain = remaining(avg: avg, odo: odo)
                Bar(value: remain / s.tankLiters, colors: [Palette.warn, Palette.good]).padding(.vertical, 10)
                Text(fuelLine(remain: remain, avg: avg, odo: odo))
                    .font(.system(size: 13)).foregroundColor(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("加滿油時按「加滿油了」，就能估算剩餘油量").font(.system(size: 13)).foregroundColor(Palette.dim)
                    .padding(.top, 6)
            }
            Text(s.fuelCalibrations > 0 ? "已用 \(s.fuelCalibrations) 次加油校正"
                 : "數值來自 ECU 噴油量，加油時填公升數會更準")
                .font(.system(size: 12)).foregroundColor(Palette.faint).padding(.top, 6)
            HStack(spacing: 10) {
                Button("加滿油了") { litres = ""; askFull = true }.buttonStyle(PillButtonStyle(primary: true))
                Button("加了一些") { litres = ""; askPartial = true }.buttonStyle(PillButtonStyle())
            }
            .padding(.top, 12)
            Button(String(format: "油箱容量 %.1f L", s.tankLiters)) {
                litres = String(format: "%.1f", s.tankLiters)
                askTank = true
            }
            .font(.system(size: 13)).foregroundColor(Palette.cyan).padding(.top, 10)
        }
        .alert("加滿油了", isPresented: $askFull) {
            TextField("加了幾公升（可不填）", text: $litres).keyboardType(.decimalPad)
            Button("記錄") {
                m.store.recordFillUp(odo: m.latest.odometerKm, litresPumped: Double(litres))
                m.storeChanged()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("油槍跳起來（跳槍）就算加滿。填上這次加的公升數，油耗會越用越準。")
        }
        .alert("加了一些", isPresented: $askPartial) {
            TextField("加了幾公升", text: $litres).keyboardType(.decimalPad)
            Button("記錄") {
                if let l = Double(litres), l > 0 {
                    m.store.recordPartialFill(litres: l)
                    m.storeChanged()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("沒加到跳槍時用這個，剩餘油量會加上這些公升數。")
        }
        .alert("油箱容量", isPresented: $askTank) {
            TextField("公升", text: $litres).keyboardType(.decimalPad)
            Button("儲存") {
                if let l = Double(litres), l >= 3, l <= 30 {
                    m.store.tankLiters = l
                    m.storeChanged()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("MT-15 是 10 L，R15 系列約 11 L。")
        }
    }

    private func remaining(avg: Double, odo: Double?) -> Double {
        let s = m.store
        let liveMl = m.trip.active ? m.trip.trip.fuelMl : 0
        var used = (s.fuelSinceFillMl + liveMl) * s.fuelFactor / 1000
        // Rides without the app aren't measured; the distance since the fill-up catches those.
        if avg > 0, let odo, s.lastFillOdo > 0 { used = max(used, (odo - s.lastFillOdo) / avg) }
        return max(0, min(s.tankLiters, s.tankLiters - used + s.addedSinceFillLiters))
    }

    private func fuelLine(remain: Double, avg: Double, odo: Double?) -> String {
        var t = String(format: "油箱估計剩 %.1f L", remain)
        if avg > 0 { t += String(format: "，還能騎約 %.0f km", remain * avg) }
        if let odo, m.store.lastFillOdo > 0 { t += String(format: " · 加油後已騎 %.0f km", odo - m.store.lastFillOdo) }
        return t
    }
}

func averageKmPerL(_ trips: [Trip], factor: Double) -> Double {
    var km = 0.0, ml = 0.0, n = 0
    for t in trips where t.fuelMl >= 20 && t.distanceKm >= 0.5 {
        km += t.distanceKm
        ml += t.fuelMl
        n += 1
        if n >= 10 { break }
    }
    let l = ml * factor / 1000
    return l > 0.05 ? km / l : -1
}

// MARK: - battery

private struct BatteryCard: View {
    var trips: [Trip]

    var body: some View {
        let lastStart = trips.first { $0.restVolts > 0 }
        let lastCharge = trips.first { $0.chargeVolts > 0 }?.chargeVolts ?? -1
        let crank = Array(trips.filter { $0.crankMinVolts > 0 }.prefix(15).map { $0.crankMinVolts }.reversed())
        Card {
            SectionLabel(text: "電瓶健康")
            if lastStart == nil && lastCharge < 0 {
                Text("累積中").number(24, Palette.dim).padding(.top, 6)
                Text("下次發動時，先開鑰匙等 app 連上再發動，就能記錄發動瞬間的電壓")
                    .font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let verdict = BatteryCard.verdict(lastStart, lastCharge)
                Text(verdict).number(24, verdict.hasPrefix("良好") ? Palette.good : verdict.hasPrefix("注意") ? Palette.warn : Palette.bad)
                    .padding(.top, 6)
                Text(details(lastStart, lastCharge)).font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("發動瞬間最低電壓（最近 15 次）").font(.system(size: 12)).foregroundColor(Palette.faint).padding(.top, 10)
            Sparkline(values: crank, floor: 9.6).padding(.top, 4)
        }
    }

    private func details(_ start: Trip?, _ charge: Double) -> String {
        var lines: [String] = []
        if let start {
            var l = String(format: "發動前 %.1f V", start.restVolts)
            if start.crankMinVolts > 0 { l += String(format: " · 發動瞬間最低 %.1f V", start.crankMinVolts) }
            lines.append(l)
        }
        if charge > 0 { lines.append(String(format: "行駛充電 %.1f V（正常 13.5–14.8 V）", charge)) }
        lines.append("每秒約 10 次取樣，發動瞬間的最低值可能抓不到最底，僅供參考")
        return lines.joined(separator: "\n")
    }

    static func verdict(_ start: Trip?, _ charge: Double) -> String {
        var bad = false, warn = false
        if let start {
            if start.restVolts < 11.9 { bad = true } else if start.restVolts < 12.2 { warn = true }
            if start.crankMinVolts > 0 {
                if start.crankMinVolts < 9.0 { bad = true } else if start.crankMinVolts < 10.0 { warn = true }
            }
        }
        if charge > 0 && (charge < 13.2 || charge > 15.2) { warn = true }
        if bad { return "偏弱，建議檢查" }
        if warn { return "注意，有點下滑" }
        return "良好"
    }
}

// MARK: - engine readings

private struct EngineTiles: View {
    var v: VehicleData

    var body: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        LazyVGrid(columns: cols, spacing: 12) {
            tile("進氣溫度", v.intakeAirC.map { "\($0)°C" })
            tile("進氣壓力", v.intakePressureKpa.map { String(format: "%.1f kPa", $0) })
            tile("大氣壓力", v.atmosphericKpa.map { String(format: "%.1f kPa", $0) })
            tile("點火提前", v.ignitionTimingDeg.map { "\($0)°" })
            tile("噴油時間", v.injectionMs.map { String(format: "%.1f ms", $0) })
            tile("節氣門感知器", v.tpsVolts.map { String(format: "%.2f V", $0) })
            tile("總里程", v.odometerKm.map { String(format: "%.1f km", $0) })
            tile("檔位", v.gear.map { $0 == 0 ? "N" : "\($0)" })
        }
    }

    private func tile(_ label: String, _ value: String?) -> some View {
        Card(padding: 14) {
            Text(label).font(.system(size: 12)).foregroundColor(Palette.dim)
            Text(value ?? "—").number(19, value == nil ? Palette.faint : Palette.text).padding(.top, 4)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

// MARK: - engine health

private struct O2Card: View {
    var v: VehicleData
    var running: Bool
    var switches: Int

    var body: some View {
        let volts = running ? v.o2Volts : nil
        Card {
            HStack {
                SectionLabel(text: "含氧感知器")
                Spacer()
                Text(volts.map { String(format: "%.2f V", $0) } ?? "—").number(18, volts == nil ? Palette.faint : Palette.text)
            }
            Bar(value: min(1, volts ?? 0), colors: [Palette.cyan, Palette.warn], height: 10).padding(.top, 10)
                .animation(.easeOut(duration: 0.15), value: volts)
            HStack {
                Text("稀（偏省）").font(.system(size: 11)).foregroundColor(Palette.faint)
                Spacer()
                Text("濃（偏油）").font(.system(size: 11)).foregroundColor(Palette.faint)
            }
            .padding(.top, 4)
            Text(caption).font(.system(size: 12))
                .foregroundColor(volts != nil && switches >= 0 && switches < 2 ? Palette.warn : Palette.dim)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var caption: String {
        guard running, v.o2Volts != nil else {
            return "發動後顯示。正常的含氧感知器會在 0.1–0.9 V 之間快速來回跳，代表 ECU 在微調油氣比。"
        }
        var s: String
        if switches < 0 { s = "巡航 20 秒後判斷感知器反應" }
        else if switches >= 6 { s = "反應正常：20 秒內跳了 \(switches) 次" }
        else if switches >= 2 { s = "反應偏慢：20 秒內只跳 \(switches) 次，可能需要多騎一段再看" }
        else { s = "幾乎沒有跳動：可能感知器老化或還沒熱，持續這樣建議檢查" }
        if let fs = v.fuelState { s += "\n現在：\(fs)（斷油或加濃時 ECU 不看含氧感知器）" }
        return s
    }
}

private struct TrimCard: View {
    var v: VehicleData

    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "燃油修正")
                Spacer()
                if let lt = v.ltftPct {
                    Text(String(format: "長期 %+.1f%%", lt)).number(18, color(lt))
                } else {
                    Text("—").number(18, Palette.faint)
                }
            }
            Text(caption).font(.system(size: 12)).foregroundColor(Palette.dim).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func color(_ lt: Double) -> Color {
        abs(lt) > 20 ? Palette.bad : abs(lt) > 10 ? Palette.warn : Palette.good
    }

    private var caption: String {
        guard let lt = v.ltftPct, let st = v.stftPct else {
            return "連上車後顯示 ECU 對噴油量的修正：長期修正反映引擎和進氣系統的狀態。"
        }
        let meaning: String
        if abs(lt) <= 10 { meaning = "正常範圍（±10% 以內）" }
        else if lt > 0 { meaning = "ECU 一直在補油：可能進氣漏氣、油壓不足或噴油嘴髒" }
        else { meaning = "ECU 一直在減油：可能噴油嘴滴漏、含氧感知器或空濾太髒" }
        return String(format: "短期 %+.1f%%（即時微調）\n", st) + meaning
    }
}

private struct FaultCard: View {
    var v: VehicleData

    var body: some View {
        let lamp = (v.fiLamp ?? 0) > 0
        let code = v.dtcCode ?? 0
        Card {
            SectionLabel(text: "故障碼 / FI 燈")
            if v.dtcCount == nil && v.fiLamp == nil {
                Text("—").number(20, Palette.faint).padding(.top, 6)
                Text("連上車後顯示").font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 4)
            } else if (v.dtcCount ?? 0) == 0 && !lamp {
                Text("正常").number(20, Palette.good).padding(.top, 6)
                Text("沒有故障碼，FI 燈未亮").font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 4)
            } else {
                Text((lamp ? "FI 燈亮" : "有故障碼") + (code != 0 ? " · \(code)" : "")).number(20, Palette.bad).padding(.top, 6)
                Text(((code != 0 ? DtcTable.describe(code) : nil) ?? "代碼不在對照表中")
                     + "\n對照表來自 Yamaha 噴射車系維修手冊，你的車型可能略有不同，請以車行檢查為準")
                    .font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
