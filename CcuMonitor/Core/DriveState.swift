import Foundation

/// What the engine is doing right now, from the ECU's fuel-system status, injection, load, throttle and rpm.
/// Debounced so the label doesn't flicker between frames.
final class DriveState {

    enum Kind: String {
        case idle, light, cruise, accel, rich, full, highRpm, fuelCut, warmRich

        var symbol: String {
            switch self {
            case .idle: return "○"
            case .light: return "◌"
            case .cruise: return "●"
            case .accel, .rich: return "▲"
            case .full: return "▲▲"
            case .highRpm: return "!"
            case .fuelCut: return "▼"
            case .warmRich: return "≈"
            }
        }

        var label: String {
            switch self {
            case .idle: return "怠速"
            case .light: return "輕油門"
            case .cruise: return "巡航・省油"
            case .accel: return "加速"
            case .rich: return "加濃・出力"
            case .full: return "全力加速"
            case .highRpm: return "高轉・接近斷油"
            case .fuelCut: return "斷油・引擎煞車"
            case .warmRich: return "冷車加濃"
            }
        }
    }

    private var pending: Kind?
    private var pendingCount = 0
    private(set) var current: Kind?

    static func classify(_ v: VehicleData, throttleFull: Double) -> Kind? {
        guard let rpm = v.engineRpm, rpm >= 300 else { return nil }
        let speed = v.speedKmh ?? 0
        let load = v.engineLoadPct ?? 0
        var thr = v.throttlePercent ?? 0
        if throttleFull > 0 { thr = thr / throttleFull * 100 }
        let noFuel = v.injectionMs == 0

        if noFuel && speed > 0 { return .fuelCut }
        if rpm >= 10500 { return .highRpm }
        if v.fuelSystem == 1 { return .warmRich }
        if speed == 0 && thr < 5 && rpm < 2500 { return .idle }
        if load >= 80 || thr >= 75 { return .full }
        if v.fuelSystem == 4 { return .rich }
        if load >= 50 || thr >= 35 { return .accel }
        if load < 30 && thr < 12 { return .light }
        return .cruise
    }

    func update(_ v: VehicleData, throttleFull: Double) {
        guard let k = DriveState.classify(v, throttleFull: throttleFull) else {
            current = nil
            pending = nil
            return
        }
        if k == pending {
            pendingCount += 1
        } else {
            pending = k
            pendingCount = 1
        }
        // Urgent states show at once; the rest need two frames in a row (~0.2 s).
        if current == nil || pendingCount >= 2 || k == .full || k == .highRpm { current = k }
    }
}
