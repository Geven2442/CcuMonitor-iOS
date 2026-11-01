import Foundation

/// Monotonic milliseconds (keeps counting while the phone sleeps), like Android's elapsedRealtime().
enum Mono {
    static func nowMs() -> Int64 {
        return Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000)
    }
}

/// One decoded snapshot of the vehicle's real-time data. Fields are nil when the frame didn't carry them.
struct VehicleData {
    var batteryVolts: Double?        // raw * 18.75 / 256
    var coolantC: Int?               // raw - 30
    var intakeAirC: Int?             // raw - 30
    var engineRpm: Int?
    var speedKmh: Int?
    var throttlePercent: Double?     // raw * 125 / 256
    var atmosphericKpa: Double?      // raw * 127 / 256
    var intakePressureKpa: Double?   // raw * 127 / 256
    var ignitionTimingDeg: Int?      // raw - 30
    var gear: Int?                   // SCCU2 only: raw - 128
    var dtcCount: Int?
    var dtcCode: Int?
    var odometerKm: Double?          // raw / 10
    var fuelMlPerSec: Double?        // 0x56 local 0x023E / 100, ~1 Hz
    var fiLamp: Int?                 // 0x56 local 0x023A (0 = off)
    var injectionMs: Double?         // 代表同期噴射時間: raw * 0.5 ms
    var tpsVolts: Double?            // TPS 電圧: raw * 5 / 256
    var o2Volts: Double?             // O2センサ電圧 (バンク1): raw * 5 / 256
    var fuelSystem: Int?             // 燃料システム状態 (2 = closed loop, 4 = open loop by driving)
    var engineLoadPct: Double?       // EG負荷率: raw * 100 / 255
    var stftPct: Double?             // short-term fuel trim: (raw - 128) * 100 / 128
    var ltftPct: Double?             // long-term fuel trim

    var receivedAt: Date?

    /// Copies every non-nil field from `o` into this snapshot.
    mutating func merge(_ o: VehicleData) {
        if let x = o.batteryVolts { batteryVolts = x }
        if let x = o.coolantC { coolantC = x }
        if let x = o.intakeAirC { intakeAirC = x }
        if let x = o.engineRpm { engineRpm = x }
        if let x = o.speedKmh { speedKmh = x }
        if let x = o.throttlePercent { throttlePercent = x }
        if let x = o.atmosphericKpa { atmosphericKpa = x }
        if let x = o.intakePressureKpa { intakePressureKpa = x }
        if let x = o.ignitionTimingDeg { ignitionTimingDeg = x }
        if let x = o.gear { gear = x }
        if let x = o.dtcCount { dtcCount = x }
        if let x = o.dtcCode { dtcCode = x }
        if let x = o.odometerKm { odometerKm = x }
        if let x = o.fuelMlPerSec { fuelMlPerSec = x }
        if let x = o.fiLamp { fiLamp = x }
        if let x = o.injectionMs { injectionMs = x }
        if let x = o.tpsVolts { tpsVolts = x }
        if let x = o.o2Volts { o2Volts = x }
        if let x = o.fuelSystem { fuelSystem = x }
        if let x = o.engineLoadPct { engineLoadPct = x }
        if let x = o.stftPct { stftPct = x }
        if let x = o.ltftPct { ltftPct = x }
        if let x = o.receivedAt { receivedAt = x }
    }

    var isEmpty: Bool {
        return batteryVolts == nil && coolantC == nil && intakeAirC == nil && engineRpm == nil
            && speedKmh == nil && odometerKm == nil && fuelMlPerSec == nil && fiLamp == nil
    }

    var isRunning: Bool { (engineRpm ?? 0) > 300 }

    /// What the ECU is doing with the fuel right now.
    var fuelState: String? {
        guard let fs = fuelSystem, isRunning else { return nil }
        switch fs {
        case 1: return "暖車加濃"
        case 2: return "巡航・省油"
        case 4: return injectionMs == 0 ? "斷油・引擎煞車" : "加濃・出力"
        default: return nil
        }
    }
}

/// Yamaha FI self-diagnosis codes from Yamaha service manuals for small FI motorcycles.
/// The bike's own list may differ slightly, so this is shown as a hint, not a diagnosis.
enum DtcTable {
    private static let codes: [Int: String] = [
        12: "曲軸位置感知器：沒有正常訊號",
        13: "進氣壓力感知器：斷路或短路",
        14: "進氣壓力感知器：管路異常（脫落、堵塞）",
        15: "節氣門位置感知器（TPS）：斷路或短路",
        16: "節氣門位置感知器（TPS）：卡住",
        19: "側柱開關：斷路（側柱放下時排檔會熄火）",
        21: "水溫感知器：斷路或短路",
        22: "進氣溫度感知器：斷路或短路",
        24: "含氧感知器：訊號異常",
        30: "傾倒感知器：偵測到車輛傾倒",
        33: "點火線圈：一次側斷路或短路",
        37: "怠速控制：怠速過高或 ISC 異常",
        39: "噴油嘴：斷路或短路",
        41: "傾倒感知器：斷路或短路",
        42: "車速感知器或空檔開關異常",
        43: "燃油系統電壓異常（油泵繼電器）",
        44: "ECU 記憶體（EEPROM）讀寫錯誤",
        46: "充電電壓異常",
        50: "ECU 內部記憶體故障"
    ]

    /// Description for the code, or nil if unknown. Some ECUs report the number as BCD (0x21 for 21).
    static func describe(_ code: Int) -> String? {
        if let s = codes[code] { return s }
        let hi = (code >> 4) & 0xF, lo = code & 0xF
        if code <= 0xFF && hi <= 9 && lo <= 9 { return codes[hi * 10 + lo] }
        return nil
    }
}
