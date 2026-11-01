import Foundation

/// One recorded engine run.
struct Trip: Codable, Identifiable {
    var id = UUID()
    var startWall = Date()
    var endWall = Date()
    var distanceKm = 0.0
    var durationSec = 0
    var movingSec = 0
    var maxRpm = 0
    var maxSpeed = 0
    var maxCoolant = -1.0
    var warmSec = -1                  // engine start -> "可以正常催"; -1 = not reached
    var fuelMl = 0.0
    var restVolts = -1.0
    var crankMinVolts = -1.0
    var chargeVolts = -1.0
    var maxLeanLeft = 0.0
    var maxLeanRight = 0.0
    var best060 = -1.0
    var startOdo = -1.0
    var endOdo = -1.0

    // Detail (optional so trips saved by older versions still decode)
    static let speedEdges = [30, 60, 90]          // 1–29, 30–59, 60–89, 90+ km/h
    static let rpmEdges = [4000, 7000, 10000]     // <4k, 4–7k, 7–10k, 10k+
    static let leanEdges = [10, 20, 30, 40]       // <10°, 10–20, 20–30, 30–40, 40°+
    var idleSec: Int?
    var speedBands: [Int]?
    var rpmBands: [Int]?
    var leanBands: [Int]?
    var corners: Int?
    var fullThrottleSec: Int?
    var fuelCutSec: Int?
    var highRpmSec: Int?
    var avgCoolant: Double?
    var avgRpm: Double?
    /// Timeline: one point per seriesStepSec: avg speed, avg rpm, coolant, max |lean|.
    var seriesStepSec: Int?
    var serSpeed: [Int]?
    var serRpm: [Int]?
    var serCool: [Int]?
    var serLean: [Int]?

    var hasDetail: Bool { !(speedBands ?? []).isEmpty }

    func kmPerL(factor: Double) -> Double {
        let l = fuelMl * factor / 1000
        return l > 0.02 && distanceKm > 0.2 ? distanceKm / l : -1
    }

    var avgSpeed: Double {
        return movingSec > 30 ? distanceKm / (Double(movingSec) / 3600) : -1
    }
}

/// Persistent ride data: trip history, oil change, fuel/tank tracking, lean calibration, best 0–60.
final class RideStore {

    static let defaultOilIntervalKm = 1500
    static let defaultTankL = 10.0
    private static let maxTrips = 200

    private let d = UserDefaults.standard

    // MARK: trips

    /// Trips live in their own file: with the timelines they grow to hundreds of KB, which doesn't belong in
    /// UserDefaults (it is rewritten as a whole and other settings change every few seconds while riding).
    private static let tripsURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("trips.json")
    }()

    private var cache: [Trip]?

    /// Oldest first, as stored.
    private func stored() -> [Trip] {
        if let cache { return cache }
        var list: [Trip] = []
        if let data = try? Data(contentsOf: RideStore.tripsURL),
           let decoded = try? JSONDecoder().decode([Trip].self, from: data) {
            list = decoded
        } else if let data = d.data(forKey: "trips"),
                  let decoded = try? JSONDecoder().decode([Trip].self, from: data) {
            // Move trips saved by older versions out of UserDefaults.
            list = decoded
            save(list)
            d.removeObject(forKey: "trips")
        }
        cache = list
        return list
    }

    private func save(_ list: [Trip]) {
        cache = list
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: RideStore.tripsURL, options: .atomic)
        }
    }

    /// Newest first.
    func trips() -> [Trip] {
        return stored().reversed()
    }

    func addTrip(_ t: Trip) {
        var list = stored()
        list.append(t)
        if list.count > RideStore.maxTrips { list.removeFirst(list.count - RideStore.maxTrips) }
        save(list)
        if t.best060 > 0 && (best060 < 0 || t.best060 < best060) { d.set(t.best060, forKey: "best060") }
        fuelSinceFillMl += t.fuelMl
    }

    func deleteTrip(id: UUID) {
        save(stored().filter { $0.id != id })
    }

    func clearTrips() {
        save([])
        d.removeObject(forKey: "trips")
        d.removeObject(forKey: "best060")
    }

    var best060: Double { d.object(forKey: "best060") as? Double ?? -1 }

    // MARK: oil

    var oilIntervalKm: Int {
        get { d.object(forKey: "oil_interval") as? Int ?? RideStore.defaultOilIntervalKm }
        set { d.set(newValue, forKey: "oil_interval") }
    }

    var oilLastKm: Double {
        get { d.object(forKey: "oil_last") as? Double ?? -1 }
        set { d.set(newValue, forKey: "oil_last") }
    }

    /// km until the next oil change, or nil if the last change isn't known.
    func oilRemainingKm(odo: Double?) -> Double? {
        guard oilLastKm >= 0, let odo else { return nil }
        return oilLastKm + Double(oilIntervalKm) - odo
    }

    // MARK: fuel

    /// Multiplier on the CCU's injection quantity, learned from fill-ups (1.0 until calibrated).
    var fuelFactor: Double { d.object(forKey: "fuel_factor") as? Double ?? 1 }
    var fuelCalibrations: Int { d.integer(forKey: "fuel_cal_n") }

    var tankLiters: Double {
        get { d.object(forKey: "tank_l") as? Double ?? RideStore.defaultTankL }
        set { d.set(newValue, forKey: "tank_l") }
    }

    /// Fuel (as measured, before factor) burnt since the last fill-up, in mL.
    var fuelSinceFillMl: Double {
        get { d.double(forKey: "fuel_since_fill") }
        set { d.set(newValue, forKey: "fuel_since_fill") }
    }

    var lastFillOdo: Double { d.object(forKey: "fill_odo") as? Double ?? -1 }
    var hasFillUp: Bool { d.bool(forKey: "has_fill") }
    var addedSinceFillLiters: Double { d.double(forKey: "added_since_fill") }

    /// A fill to full. If the litres pumped are known, the injection measurement is calibrated against them
    /// (blended with earlier fill-ups so one sloppy fill doesn't throw it off).
    func recordFillUp(odo: Double?, litresPumped: Double?) {
        let measuredMl = fuelSinceFillMl
        if let litres = litresPumped {
            let total = litres + addedSinceFillLiters   // partial top-ups since the last full fill were burnt too
            if total > 0.5 && measuredMl > 500 && hasFillUp {
                let sample = total * 1000 / measuredMl
                if sample > 0.3 && sample < 3 {
                    let n = fuelCalibrations
                    let w = Double(min(n, 4))
                    let blended = n == 0 ? sample : (fuelFactor * w + sample) / (w + 1)
                    d.set(blended, forKey: "fuel_factor")
                    d.set(n + 1, forKey: "fuel_cal_n")
                }
            }
        }
        d.set(0.0, forKey: "fuel_since_fill")
        d.set(0.0, forKey: "added_since_fill")
        d.set(true, forKey: "has_fill")
        if let odo { d.set(odo, forKey: "fill_odo") }
    }

    /// A top-up that didn't fill the tank: adds to the estimate without resetting it to full.
    func recordPartialFill(litres: Double) {
        d.set(addedSinceFillLiters + litres, forKey: "added_since_fill")
    }

    // MARK: lean

    var leanZero: Double? {
        get { d.object(forKey: "lean_zero") as? Double }
        set { d.set(newValue, forKey: "lean_zero") }
    }

    // MARK: misc

    var lastOilAlertDay: Int {
        get { d.object(forKey: "oil_alert_day") as? Int ?? -1 }
        set { d.set(newValue, forKey: "oil_alert_day") }
    }
}
