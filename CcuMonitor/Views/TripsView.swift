import SwiftUI

/// 紀錄: summary, the trip in progress, and saved trips.
struct TripsView: View {
    @EnvironmentObject var m: CcuManager
    @State private var confirmClear = false
    @State private var openTrip: Trip?

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.dateFormat = "M/d（EEE）HH:mm"
        return f
    }()

    var body: some View {
        let _ = m.tripsVersion
        let trips = m.store.trips()
        let km = trips.reduce(0.0) { $0 + $1.distanceKm }
        let best = m.store.best060
        let factor = m.store.fuelFactor
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                summary("\(trips.count)", "趟", Palette.text)
                summary(Fmt.thousands(Int(km.rounded())), "公里", Palette.text)
                summary(best > 0 ? String(format: "%.1f s", best) : "—", "最佳 0–60", best > 0 ? Palette.cyan : Palette.faint)
            }

            if m.trip.active {
                let t = m.trip
                Card {
                    HStack {
                        Circle().fill(Palette.good).frame(width: 8, height: 8)
                        SectionLabel(text: "進行中")
                    }
                    Text(liveText(t)).font(.system(size: 14)).foregroundColor(Palette.text).padding(.top, 8)
                }
            }

            if trips.isEmpty {
                Text("還沒有行程。發動並騎一段，熄火 2 分鐘後會自動存成一趟。")
                    .font(.system(size: 13)).foregroundColor(Palette.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            } else {
                ForEach(trips.prefix(50)) { t in
                    Button {
                        openTrip = t
                    } label: {
                        TripRow(t: t, factor: factor, date: TripsView.dateFmt.string(from: t.startWall))
                    }
                    .buttonStyle(.plain)
                }
                Button("清除紀錄") { confirmClear = true }
                    .buttonStyle(PillButtonStyle())
                    .padding(.top, 4)
            }
        }
        .confirmationDialog("清除所有行程紀錄？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { m.clearTrips() }
        }
        .fullScreenCover(item: $openTrip) { t in
            TripDetailView(t: t, factor: factor, onDelete: {
                m.deleteTrip(t)
                openTrip = nil
            })
        }
    }

    private func liveText(_ t: TripRecorder) -> String {
        var line = String(format: "%.1f km · 騎乘 ", t.liveDistanceKm) + Fmt.clock(t.liveMovingSec)
        line += "\n最高 " + Fmt.thousands(t.trip.maxRpm) + " rpm · \(t.trip.maxSpeed) km/h"
        if t.lastRun060 > 0 { line += String(format: " · 剛才 0–60 %.1f s", t.lastRun060) }
        return line
    }

    private func summary(_ value: String, _ label: String, _ color: Color) -> some View {
        Card(padding: 14) {
            Text(value).number(22, color)
            Text(label).font(.system(size: 12)).foregroundColor(Palette.dim)
        }
    }
}

private struct TripRow: View {
    var t: Trip
    var factor: Double
    var date: String

    var body: some View {
        let avg = t.avgSpeed
        let kpl = t.kmPerL(factor: factor)
        Card(padding: 14) {
            HStack {
                Text(date).font(.system(size: 13)).foregroundColor(Palette.dim)
                Spacer()
                Text(Fmt.minutes(t.durationSec)).font(.system(size: 13)).foregroundColor(Palette.dim)
            }
            HStack {
                stat(String(format: "%.1f", t.distanceKm), "km")
                stat(avg > 0 ? String(format: "%.0f", avg) : "—", "均速")
                stat(kpl > 0 ? String(format: "%.1f", kpl) : "—", "km/L")
                stat(String(format: "%.1fk", Double(t.maxRpm) / 1000), "最高轉速")
            }
            .padding(.vertical, 6)
            Text(more).font(.system(size: 12)).foregroundColor(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            Text("詳細 ›").font(.system(size: 12, weight: .bold)).foregroundColor(Palette.cyan)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 6)
        }
    }

    private var more: String {
        var s = "極速 \(t.maxSpeed) km/h"
        if t.maxLeanLeft > 1 || t.maxLeanRight > 1 {
            s += String(format: " · 壓車 左 %.0f° 右 %.0f°", t.maxLeanLeft, t.maxLeanRight)
        }
        if t.best060 > 0 { s += String(format: " · 0–60 %.1f s", t.best060) }
        if t.warmSec > 0 { s += " · 暖車 " + Fmt.clock(t.warmSec) }
        if t.maxCoolant > 0 { s += String(format: " · 最高水溫 %.0f°C", t.maxCoolant) }
        return s
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).number(19)
            Text(label).font(.system(size: 11)).foregroundColor(Palette.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
