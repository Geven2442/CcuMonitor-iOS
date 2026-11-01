import Foundation

/// Builds one Trip per engine run: distance, time, peaks, fuel, battery behaviour around the start,
/// 0–60 km/h. Fed on every frame (main thread).
final class TripRecorder {

    private static let runningRpm = 300
    private static let endAfterOffMs: Int64 = 120_000
    private static let crankWindowMs: Int64 = 3_000
    private static let restLookbackMs: Int64 = 60_000

    private let onFinished: (Trip) -> Void

    private(set) var active = false
    private(set) var trip = Trip()
    private var startElapsed: Int64 = 0
    private var lastRunningAt: Int64 = 0
    private var lastSampleAt: Int64 = 0
    private var speedKm = 0.0
    private var chargeSum = 0.0
    private var chargeN = 0
    private var crankWindowEnd: Int64 = 0
    private var movingAcc = 0.0

    // 0–60 km/h
    private var z60Armed = false
    private var z60Start: Int64 = -1
    private(set) var lastRun060 = -1.0

    // detail
    private static let seriesMax = 360
    private var idleAcc = 0.0, fullAcc = 0.0, cutAcc = 0.0, hiAcc = 0.0
    private var speedAcc = [Double](repeating: 0, count: 4)
    private var rpmAcc = [Double](repeating: 0, count: 4)
    private var leanAcc = [Double](repeating: 0, count: 5)
    private var coolSum = 0.0, rpmSum = 0.0
    private var coolN = 0, rpmN = 0
    private var corners = 0, cornerSide = 0
    private var series: [[Int]] = []
    private var seriesStep = 10
    private var bucketStart: Int64 = 0
    private var bSpeed = 0.0, bRpm = 0.0
    private var bN = 0
    private var bLean = 0.0
    private var bCool = 0

    // key-on voltage history before the engine starts
    private var volts: [(t: Int64, v: Double, rpm: Int)] = []

    init(onFinished: @escaping (Trip) -> Void) {
        self.onFinished = onFinished
    }

    /// Returns true when this frame started a new trip.
    @discardableResult
    func onFrame(_ v: VehicleData, now: Int64, warm: WarmUpTracker, lean: Double? = nil,
                 kind: DriveState.Kind? = nil) -> Bool {
        let rpm = v.engineRpm ?? 0
        let running = rpm > TripRecorder.runningRpm

        if let b = v.batteryVolts {
            volts.append((now, b, rpm))
            while let f = volts.first, now - f.t > TripRecorder.restLookbackMs { volts.removeFirst() }
        }

        var started = false
        if running && !active {
            start(v, now: now)
            started = true
        }
        guard active else { return false }

        let dt = lastSampleAt == 0 ? 0 : min(1.0, Double(now - lastSampleAt) / 1000)
        lastSampleAt = now
        if running { lastRunningAt = now }

        let speed = v.speedKmh ?? 0
        if speed > 0 {
            speedKm += Double(speed) * dt / 3600
            movingAcc += dt
        }
        trip.maxRpm = max(trip.maxRpm, rpm)
        trip.maxSpeed = max(trip.maxSpeed, speed)
        if let c = v.coolantC { trip.maxCoolant = max(trip.maxCoolant, Double(c)) }
        if running, let f = v.fuelMlPerSec { trip.fuelMl += f * dt }
        if let b = v.batteryVolts {
            if now <= crankWindowEnd && b > 0 {
                trip.crankMinVolts = trip.crankMinVolts < 0 ? b : min(trip.crankMinVolts, b)
            }
            if rpm > 3000 {
                chargeSum += b
                chargeN += 1
            }
        }
        if let odo = v.odometerKm, odo > 0 {
            if trip.startOdo < 0 { trip.startOdo = odo }
            trip.endOdo = odo
        }
        if warm.readyAt > 0 && trip.warmSec < 0 && !warm.hotRestart {
            trip.warmSec = Int(max(0, (warm.readyAt - warm.engineStartAt) / 1000))
        }
        track060(speed, now)
        trackDetail(v, rpm: rpm, speed: speed, running: running, dt: dt, now: now, lean: lean, kind: kind)
        return started
    }

    private func trackDetail(_ v: VehicleData, rpm: Int, speed: Int, running: Bool, dt: Double, now: Int64,
                             lean: Double?, kind: DriveState.Kind?) {
        if running {
            if speed == 0 { idleAcc += dt }
            rpmAcc[TripRecorder.band(rpm, Trip.rpmEdges)] += dt
            rpmSum += Double(rpm)
            rpmN += 1
            if let c = v.coolantC {
                coolSum += Double(c)
                coolN += 1
            }
            if kind == .full { fullAcc += dt }
            if kind == .fuelCut { cutAcc += dt }
            if rpm >= 10000 { hiAcc += dt }
        }
        if speed > 0 { speedAcc[TripRecorder.band(speed, Trip.speedEdges)] += dt }
        var leanOk = false
        if let l = lean, speed >= 15, abs(l) <= 65 {
            leanOk = true
            leanAcc[TripRecorder.band(Int(abs(l)), Trip.leanEdges)] += dt
            if l > 15 && cornerSide != 1 {
                corners += 1
                cornerSide = 1
            } else if l < -15 && cornerSide != -1 {
                corners += 1
                cornerSide = -1
            } else if abs(l) < 8 {
                cornerSide = 0
            }
        }

        if bucketStart == 0 { bucketStart = now }
        bSpeed += Double(speed)
        bRpm += Double(rpm)
        bN += 1
        if leanOk, let l = lean { bLean = max(bLean, abs(l)) }
        if let c = v.coolantC { bCool = c }
        if now - bucketStart >= Int64(seriesStep) * 1000 { closeBucket(now) }
    }

    private func closeBucket(_ now: Int64) {
        guard bN > 0 else { return }
        series.append([Int((bSpeed / Double(bN)).rounded()), Int((bRpm / Double(bN)).rounded()), bCool,
                       Int(bLean.rounded())])
        bucketStart = now
        bSpeed = 0
        bRpm = 0
        bN = 0
        bLean = 0
        if series.count >= TripRecorder.seriesMax {
            // Long ride: halve the resolution so the record stays small.
            var merged: [[Int]] = []
            var i = 0
            while i + 1 < series.count {
                let a = series[i], b = series[i + 1]
                merged.append([(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, b[2], max(a[3], b[3])])
                i += 2
            }
            if series.count % 2 == 1, let last = series.last { merged.append(last) }
            series = merged
            seriesStep *= 2
        }
    }

    private static func band(_ value: Int, _ edges: [Int]) -> Int {
        var i = 0
        while i < edges.count && value >= edges[i] { i += 1 }
        return i
    }

    private func track060(_ speed: Int, _ now: Int64) {
        if speed == 0 {
            z60Armed = true
            z60Start = -1
            return
        }
        guard z60Armed else { return }
        if z60Start < 0 { z60Start = now }
        let secs = Double(now - z60Start) / 1000
        if secs > 20 {
            z60Armed = false
        } else if speed >= 60 {
            lastRun060 = secs
            if trip.best060 < 0 || secs < trip.best060 { trip.best060 = secs }
            z60Armed = false
        }
    }

    private func start(_ v: VehicleData, now: Int64) {
        active = true
        trip = Trip()
        trip.startWall = Date()
        startElapsed = now
        lastRunningAt = now
        lastSampleAt = 0
        speedKm = 0
        movingAcc = 0
        chargeSum = 0
        chargeN = 0
        z60Armed = false
        z60Start = -1
        lastRun060 = -1
        idleAcc = 0
        fullAcc = 0
        cutAcc = 0
        hiAcc = 0
        speedAcc = [Double](repeating: 0, count: 4)
        rpmAcc = [Double](repeating: 0, count: 4)
        leanAcc = [Double](repeating: 0, count: 5)
        coolSum = 0
        rpmSum = 0
        coolN = 0
        rpmN = 0
        corners = 0
        cornerSide = 0
        series = []
        seriesStep = 10
        bucketStart = 0
        bSpeed = 0
        bRpm = 0
        bN = 0
        bLean = 0
        bCool = v.coolantC ?? 0
        // Resting voltage = last key-on reading with the engine stopped; cranking dip = lowest reading around
        // the start. Only when the start itself was seen, not when monitoring joined mid-ride.
        var sawStart = false
        for s in volts where s.rpm < 100 && s.v > 0 {
            trip.restVolts = s.v
            if now - s.t <= 10_000 { sawStart = true }
        }
        if sawStart {
            crankWindowEnd = now + TripRecorder.crankWindowMs
            for s in volts where now - s.t <= TripRecorder.crankWindowMs && s.v > 0 {
                trip.crankMinVolts = trip.crankMinVolts < 0 ? s.v : min(trip.crankMinVolts, s.v)
            }
        } else {
            crankWindowEnd = 0
            trip.restVolts = -1
        }
        if let odo = v.odometerKm, odo > 0 { trip.startOdo = odo }
    }

    /// Ends the trip at the last moment the engine was seen running (monitoring stopped, app closed).
    func finishAtLastRun() {
        finish(endElapsed: lastRunningAt)
    }

    /// Ends the trip once the engine has been off for two minutes.
    func tick(now: Int64) {
        if active && now - lastRunningAt > TripRecorder.endAfterOffMs { finish(endElapsed: lastRunningAt) }
    }

    func finish(endElapsed: Int64) {
        guard active else { return }
        active = false
        var t = trip
        t.durationSec = Int(max(0, (endElapsed - startElapsed) / 1000))
        t.endWall = t.startWall.addingTimeInterval(Double(t.durationSec))
        t.movingSec = Int(movingAcc)
        let odoKm = t.startOdo > 0 && t.endOdo > t.startOdo ? t.endOdo - t.startOdo : 0
        t.distanceKm = odoKm >= 1 ? odoKm : speedKm
        if chargeN > 0 { t.chargeVolts = chargeSum / Double(chargeN) }
        closeBucket(endElapsed)
        t.idleSec = Int(idleAcc.rounded())
        t.speedBands = speedAcc.map { Int($0.rounded()) }
        t.rpmBands = rpmAcc.map { Int($0.rounded()) }
        t.leanBands = leanAcc.map { Int($0.rounded()) }
        t.corners = corners
        t.fullThrottleSec = Int(fullAcc.rounded())
        t.fuelCutSec = Int(cutAcc.rounded())
        t.highRpmSec = Int(hiAcc.rounded())
        t.avgCoolant = coolN > 0 ? coolSum / Double(coolN) : nil
        t.avgRpm = rpmN > 0 ? rpmSum / Double(rpmN) : nil
        t.seriesStepSec = seriesStep
        t.serSpeed = series.map { $0[0] }
        t.serRpm = series.map { $0[1] }
        t.serCool = series.map { $0[2] }
        t.serLean = series.map { $0[3] }
        // Skip engine-only checks (started and stopped without riding).
        if t.durationSec < 60 && t.distanceKm < 0.2 { return }
        onFinished(t)
    }

    var liveDistanceKm: Double {
        guard active else { return 0 }
        let odoKm = trip.startOdo > 0 && trip.endOdo > trip.startOdo ? trip.endOdo - trip.startOdo : 0
        return odoKm >= 1 ? odoKm : speedKm
    }

    var liveMovingSec: Int { active ? Int(movingAcc) : 0 }
}
