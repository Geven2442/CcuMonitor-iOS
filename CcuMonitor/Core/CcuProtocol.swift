import Foundation
import CoreBluetooth

/// Yamaha SCCU protocol over the Nordic UART Service, as used by Y-Connect and YamahaMotorOn.
///
/// Frame layout (both directions):
///   [start byte][groups][ localId(2) | length(1) | data(length) ]... [counter][checksum]
/// The checksum makes the byte sum of the whole frame a multiple of 256.
enum CcuProtocol {

    static let nusService = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    /// Phone -> CCU (write).
    static let nusTx = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    /// CCU -> phone (notify).
    static let nusRx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    static let namePrefixes = ["YCCU_", "YSCCU_"]

    static let startRealdataSccu1: UInt8 = 0x55
    static let startRealdataSccu2: UInt8 = 0x6B
    static let startPhoneInfo: UInt8 = 0xA6
    static let startCanSccu1: UInt8 = 0x56

    private static let startBytes: Set<UInt8> = [
        0x55, 0x56, 0x59, 0x5A, 0x5B, 0xA6, 0xA9, 0xAA,   // SCCU1
        0x60, 0x61, 0x62, 0x6A, 0x6B, 0x6C, 0x6E          // SCCU2 / SCCU2 EV
    ]

    static let localRealdata = 0x0001
    static let localOdometer = 0x0048
    static let localClock = 0x058A
    static let localFiLamp = 0x023A
    static let localInjection = 0x023E

    enum CcuType: String {
        case unknown = "UNKNOWN", sccu1 = "SCCU1", sccu2 = "SCCU2"
    }

    static func isStartByte(_ b: UInt8) -> Bool { startBytes.contains(b) }

    static func hasCcuName(_ name: String?) -> Bool {
        guard let name else { return false }
        return namePrefixes.contains { name.hasPrefix($0) }
    }

    static func sum(_ b: [UInt8], _ from: Int, _ to: Int) -> Int {
        var s = 0
        var i = from
        while i < to {
            s += Int(b[i])
            i += 1
        }
        return s
    }

    static func checksumOk(_ b: [UInt8], _ len: Int) -> Bool {
        return len >= 4 && (sum(b, 0, len) & 0xFF) == 0
    }

    static func checksumFor(_ b: [UInt8], _ len: Int) -> UInt8 {
        return UInt8((256 - (sum(b, 0, len) & 0xFF)) & 0xFF)
    }

    // MARK: - framing

    /// Rebuilds frames from BLE notifications. A notification usually carries one whole frame,
    /// but frames can be split across notifications or packed together.
    final class FrameAssembler {
        private static let maxBuffer = 1024
        private var buf: [UInt8] = []
        private var droppedBytes = 0

        func reset() {
            buf = []
            droppedBytes = 0
        }

        func takeDroppedBytes() -> Int {
            let d = droppedBytes
            droppedBytes = 0
            return d
        }

        func push(_ chunk: [UInt8]) -> [[UInt8]] {
            var out: [[UInt8]] = []
            guard let first = chunk.first else { return out }

            if !buf.isEmpty && CcuProtocol.isStartByte(first)
                && CcuProtocol.completeLength(chunk, chunk.count) == chunk.count {
                // A fresh, complete frame arrived: whatever was waiting was a broken fragment.
                droppedBytes += buf.count
                buf = []
            }
            if buf.isEmpty && !CcuProtocol.isStartByte(first) {
                droppedBytes += chunk.count
                return out
            }
            buf.append(contentsOf: chunk)

            while !buf.isEmpty {
                let n = CcuProtocol.completeLength(buf, buf.count)
                if n > 0 {
                    out.append(Array(buf[0..<n]))
                    buf = Array(buf[n...])
                    if let b0 = buf.first, !CcuProtocol.isStartByte(b0) {
                        droppedBytes += buf.count
                        buf = []
                    }
                } else {
                    if buf.count > FrameAssembler.maxBuffer {
                        droppedBytes += buf.count
                        buf = []
                    }
                    break
                }
            }
            return out
        }
    }

    /// Length of the complete frame at the start of `b`, or 0 if more bytes are needed.
    static func completeLength(_ b: [UInt8], _ n: Int) -> Int {
        guard n >= 4, isStartByte(b[0]) else { return 0 }
        let start = b[0]
        let tlv = start == startRealdataSccu1 || start == startRealdataSccu2 || start == startPhoneInfo
            || start == startCanSccu1
        if !tlv { return checksumOk(b, n) ? n : 0 }

        var p = 2
        var earlier = -1
        while true {
            if p > 2 && p + 2 <= n && checksumOk(b, p + 2) {
                if p + 2 == n { return n }
                if earlier < 0 && p + 2 < n && isStartByte(b[p + 2]) { earlier = p + 2 }
            }
            if p + 3 > n { break }
            let len = Int(b[p + 2])
            if p + 3 + len > n { break }
            p += 3 + len
        }
        return max(earlier, 0)
    }

    // MARK: - decoding

    /// Splits a frame's body into its locals (id -> data). nil if the frame isn't TLV-shaped.
    static func locals(_ f: [UInt8]) -> [Int: [UInt8]]? {
        var m: [Int: [UInt8]] = [:]
        let end = f.count - 2   // counter + checksum
        var p = 2
        while p < end {
            if p + 3 > end { return nil }
            let id = (Int(f[p]) << 8) | Int(f[p + 1])
            let len = Int(f[p + 2])
            if p + 3 + len > end { return nil }
            m[id] = Array(f[(p + 3)..<(p + 3 + len)])
            p += 3 + len
        }
        return m
    }

    static func typeOf(_ frame: [UInt8]) -> CcuType {
        guard let s = frame.first else { return .unknown }
        if s == startRealdataSccu1 { return .sccu1 }
        if s == startRealdataSccu2 { return .sccu2 }
        return .unknown
    }

    /// Decodes ICE real-time data (0x55 groups 2 or 0x6B groups 5) and 0x56 CAN frames. nil for other frames.
    static func decodeVehicle(_ f: [UInt8], now: Date) -> VehicleData? {
        guard f.count >= 6, checksumOk(f, f.count) else { return nil }
        let start = f[0]
        let groups = f[1]
        let sccu1 = start == startRealdataSccu1 && groups == 0x02
        let sccu2 = start == startRealdataSccu2 && groups == 0x05
        if start == startCanSccu1 && groups == 0x05 { return decodeCan(f, now: now) }
        guard sccu1 || sccu2, let locals = locals(f) else { return nil }

        var v = VehicleData()
        v.receivedAt = now

        let d = locals[localRealdata]
        if let d {
            v.engineRpm = u16(d, 0)
            v.speedKmh = u8(d, 2)
            if let ign = u8(d, 4) { v.ignitionTimingDeg = ign - 30 }
            // While the key turns on or off the CCU reports nonsense like 0.07–3.8 V (seen in real logs). A battery
            // that can still crank never reads that low, so anything under 5 V is "no reading", not a voltage.
            if let bat = u8(d, 6), Double(bat) * 18.75 / 256 >= 5 { v.batteryVolts = Double(bat) * 18.75 / 256 }
            if let thr = u8(d, 8) { v.throttlePercent = Double(thr) * 125 / 256 }
            if let cool = u8(d, 14) { v.coolantC = cool - 30 }
            if let air = u8(d, 15) { v.intakeAirC = air - 30 }
            if let map = u8(d, 16) { v.intakePressureKpa = Double(map) * 127 / 256 }
            if let atm = u8(d, 18) { v.atmosphericKpa = Double(atm) * 127 / 256 }
            if sccu2, let g = u8(d, 19) { v.gear = g - 128 }
            v.dtcCount = u8(d, 23)
            v.dtcCode = u16(d, 24)
            // Extra engine data (layout from Y-Connect's LocalId0x0001; fuel trims in OBD form, 128 = none).
            if let x = u8(d, 3) { v.injectionMs = Double(x) * 0.5 }
            if let x = u8(d, 7) { v.tpsVolts = Double(x) * 5 / 256 }
            if let x = u8(d, 11) { v.o2Volts = Double(x) * 5 / 256 }
            v.fuelSystem = u8(d, 26)
            if let x = u8(d, 27) { v.engineLoadPct = Double(x) * 100 / 255 }
            if let x = u8(d, 29) { v.stftPct = Double(x - 128) * 100 / 128 }
            if let x = u8(d, 30) { v.ltftPct = Double(x - 128) * 100 / 128 }
        }
        let odo = locals[localOdometer]
        if let odo, let raw = u32(odo, 0), raw > 0 {
            // The CCU reports 0 in the last frame before the ignition turns off; keep the previous reading.
            v.odometerKm = Double(raw) / 10
        }
        if v.isEmpty && d == nil && odo == nil { return nil }
        return v
    }

    /// 0x56 CAN frame: fuel injection quantity and the FI lamp.
    static func decodeCan(_ f: [UInt8], now: Date) -> VehicleData? {
        guard let locals = locals(f) else { return nil }
        var v = VehicleData()
        v.receivedAt = now
        if let inj = locals[localInjection], let raw = u16(inj, 0) { v.fuelMlPerSec = Double(raw) / 100 }
        if let lamp = locals[localFiLamp] { v.fiLamp = u8(lamp, 1) }   // byte 0 = blink, byte 1 = lamp
        return v.fuelMlPerSec == nil && v.fiLamp == nil ? nil : v
    }

    static func u8(_ d: [UInt8], _ i: Int) -> Int? {
        return i < d.count ? Int(d[i]) : nil
    }

    static func u16(_ d: [UInt8], _ i: Int) -> Int? {
        return i + 1 < d.count ? (Int(d[i]) << 8) | Int(d[i + 1]) : nil
    }

    static func u32(_ d: [UInt8], _ i: Int) -> Int? {
        guard i + 3 < d.count else { return nil }
        return (Int(d[i]) << 24) | (Int(d[i + 1]) << 16) | (Int(d[i + 2]) << 8) | Int(d[i + 3])
    }

    // MARK: - encoding

    /// The meter's phone-battery field holds the percentage shifted up one bit (percent × 2), exactly as
    /// YamahaMotorOn writes it (max 100). Both apps write this field, so it has to match byte for byte;
    /// the raw percentage made the meter show about half the real charge.
    static func batteryByte(_ percent: Int) -> UInt8 {
        return UInt8(max(0, min(100, percent)) << 1)
    }

    /// SCCU1 clock frame (MessageId 0xA6 + LocalId 0x058A):
    /// A6 01 05 8A 08 [year hi][year lo][month][day][hour][min][sec][phone battery % × 2] [counter][checksum]
    static func buildSccu1ClockFrame(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int,
                                     phoneBatteryPercent: Int, counter: Int) -> [UInt8] {
        var f = [UInt8](repeating: 0, count: 15)
        f[0] = startPhoneInfo
        f[1] = 0x01
        f[2] = UInt8((localClock >> 8) & 0xFF)
        f[3] = UInt8(localClock & 0xFF)
        f[4] = 0x08
        f[5] = UInt8((year >> 8) & 0xFF)
        f[6] = UInt8(year & 0xFF)
        f[7] = UInt8(month & 0xFF)
        f[8] = UInt8(day & 0xFF)
        f[9] = UInt8(hour & 0xFF)
        f[10] = UInt8(minute & 0xFF)
        f[11] = UInt8(second & 0xFF)
        f[12] = batteryByte(phoneBatteryPercent)
        f[13] = UInt8(counter & 0xFF)
        f[14] = checksumFor(f, 14)
        return f
    }

    static func hex(_ b: [UInt8]) -> String {
        return b.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}
