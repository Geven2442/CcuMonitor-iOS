import Foundation

/// Works out the gear from road speed ÷ engine speed, since the CCU doesn't report it on these bikes.
/// Seeded with the MT-15 V2 / R15 V3 / V4 gearbox and a scale factor that learns the real gearing,
/// tyre size and speedometer error while riding.
final class GearEstimator {

    // km/h per 1000 rpm in each gear: primary 73/24, final 48/14, 140/70-17 rear tyre.
    private static let kmhPerKrpm: [Double] = [3.96, 5.98, 8.23, 9.82, 11.72, 13.36]
    private static let tolerance = 0.05
    private static let confirmFrames = 3
    private static let holdMs: Int64 = 1500

    private var scale: Double
    private var candidate = -1
    private var candidateCount = 0
    private var lastMatchAt: Int64 = 0
    private var learnCount = 0

    /// Current gear 1...6, or nil when not in gear / clutch pulled / too slow to tell.
    private(set) var gear: Int?

    init() {
        let saved = UserDefaults.standard.double(forKey: "gear_scale")
        scale = saved > 0 ? saved : 0.985
    }

    func update(_ v: VehicleData, now: Int64) {
        let rpm = v.engineRpm ?? 0
        let speed = v.speedKmh ?? 0
        var match = -1
        var ratio = 0.0
        if rpm >= 1500 && speed >= 10 {
            ratio = Double(speed) * 1000 / Double(rpm)
            var best = Double.greatestFiniteMagnitude
            for (g, k) in GearEstimator.kmhPerKrpm.enumerated() {
                let err = abs(log(ratio / (k * scale)))
                if err < best {
                    best = err
                    match = g
                }
            }
            if best > GearEstimator.tolerance { match = -1 }
        }
        if match >= 0 {
            if match == candidate {
                candidateCount += 1
            } else {
                candidate = match
                candidateCount = 1
            }
            if candidateCount >= GearEstimator.confirmFrames {
                gear = match + 1
                lastMatchAt = now
                let s = ratio / GearEstimator.kmhPerKrpm[match]
                if speed >= 20 { scale = max(0.88, min(1.12, scale * 0.995 + s * 0.005)) }
                learnCount += 1
                if learnCount % 600 == 0 { UserDefaults.standard.set(scale, forKey: "gear_scale") }
            }
        } else {
            candidate = -1
            candidateCount = 0
            if gear != nil && now - lastMatchAt > GearEstimator.holdMs { gear = nil }
        }
        if speed == 0 { gear = nil }
    }
}
