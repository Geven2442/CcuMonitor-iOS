import Foundation

/// Engine-protection warm-up logic (same rules as the Android version).
///
/// Official Yamaha anchors: thermostat opens 74–78 °C (fully open 90 °C); service-manual idle checks assume
/// coolant 80–100 °C; break-in caps of 5,000 / 7,500 rpm. The rev caps per band and the oil "soak" time after
/// 80 °C are conservative general guidance, because the oil lags the coolant and there's no oil temperature.
final class WarmUpTracker {

    enum Stage: String {
        case off          // engine not running
        case startWait    // just started: wait for the fast idle to drop or 30 s
        case warming      // riding gently, coolant below 80 °C
        case soaking      // coolant at 80 °C, waiting for the oil to catch up
        case ready        // fine to use the full rev range
    }

    static let tReady = 80
    static let tReset = 72
    /// The oil already takes up heat while the coolant climbs through this temperature, so the soak counts from here.
    static let tSoakStart = 70
    /// Warm-up standard: 0 = 保守, 1 = 標準 (default), 2 = 寬鬆. Only the oil soak and minimum time change.
    static let profileNames = ["保守", "標準", "寬鬆"]
    private static let soakBaseS = [360.0, 210, 90]
    private static let soakAddBelow25 = [60.0, 30, 0]
    private static let soakAddBelow15 = [180.0, 90, 30]
    private static let minTotalColdS = [480.0, 360, 240]
    private static let rideSpeed = 10
    private static let idleWeight = 0.3
    private static let goMaxMs: Int64 = 30_000
    private static let goMinMs: Int64 = 8_000
    private static let idleDropRpm = 250
    private static let rateWindowMs: Int64 = 60_000
    private static let rateMinSpanMs: Int64 = 15_000

    var stage: Stage = .off
    private(set) var engineStartAt: Int64 = 0
    private(set) var readyToGoAt: Int64 = 0
    private(set) var readyAt: Int64 = 0
    private(set) var startCoolant = 0
    private(set) var coolant = 0
    private(set) var peakIdleRpm = 0
    private(set) var coldestIntake: Int?
    private(set) var soakSeconds = 0.0
    private(set) var soakTarget = 240.0
    private(set) var profile = 1
    private(set) var hotRestart = false
    private(set) var risePerMin = 0.0

    /// How warm the oil already was when this run started, 0...1: from the coolant at start and, when the app
    /// saw the previous run, how warm it got then and how long the engine has been off since.
    private(set) var startCredit = 0.0
    /// Engine was still fully warm at start (short stop): ready straight away.
    private(set) var instantReady = false
    /// Minutes the engine had been off before this run, or -1 if unknown.
    private(set) var offMinutes = -1.0
    private var lastSaveAt: Int64 = 0

    // Remembers the end of the previous run across app launches.
    private static let memWall = "warm_last_wall"
    private static let memWarmth = "warm_last_warmth"

    private var lastUpdate: Int64 = 0
    private var lastRunningAt: Int64 = 0
    private var samples: [(t: Int64, c: Int)] = []

    func update(_ v: VehicleData, now: Int64) {
        guard let rpm = v.engineRpm, rpm > 300, let cool = v.coolantC else {
            // Treat a short stall (or a missed frame) as still the same ride.
            if stage != .off && now - lastRunningAt > 15_000 { stage = .off }
            return
        }
        if stage == .off { start(v, cool, now) }
        lastRunningAt = now
        let dt = min(2.0, max(0, Double(now - lastUpdate) / 1000))
        lastUpdate = now

        coolant = cool
        let speed = v.speedKmh ?? 0
        let sinceStart = now - engineStartAt

        if sinceStart < 60_000, let air = v.intakeAirC {
            coldestIntake = coldestIntake.map { min($0, air) } ?? air
            soakTarget = targetFor(coldestIntake)
        }

        if samples.last == nil || now - samples.last!.t >= 1000 { samples.append((now, coolant)) }
        while let f = samples.first, now - f.t > WarmUpTracker.rateWindowMs { samples.removeFirst() }
        risePerMin = slopePerMinute()

        // oil soak: riding counts fully, idling only partly; cooling back down slowly gives it back
        if coolant >= WarmUpTracker.tSoakStart {
            soakSeconds += speed >= WarmUpTracker.rideSpeed ? dt : dt * WarmUpTracker.idleWeight
        } else if coolant < WarmUpTracker.tReset && risePerMin < -0.5 {
            soakSeconds = max(0, soakSeconds - 2 * dt)
        }

        if readyToGoAt == 0 {
            let idling = (v.throttlePercent ?? 0) < 3 && speed == 0
            if idling { peakIdleRpm = max(peakIdleRpm, rpm) }
            let idleDropped = idling && peakIdleRpm > 0 && rpm <= peakIdleRpm - WarmUpTracker.idleDropRpm
                && sinceStart >= WarmUpTracker.goMinMs
            if sinceStart >= WarmUpTracker.goMaxMs || idleDropped || speed > 5 || startCoolant >= 60 { readyToGoAt = now }
        }

        let ready = coolant >= WarmUpTracker.tReady && soakSeconds >= soakTarget
            && Double(sinceStart) / 1000 >= minTotalSeconds
        if stage == .ready && coolant >= WarmUpTracker.tReset {
            // stay ready unless it has cooled right down again
        } else if ready {
            if stage != .ready { readyAt = now }
            stage = .ready
        } else if readyToGoAt == 0 {
            stage = .startWait
        } else if coolant >= WarmUpTracker.tReady {
            stage = .soaking
        } else {
            stage = .warming
        }

        if lastSaveAt == 0 || now - lastSaveAt >= 10_000 {
            lastSaveAt = now
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: WarmUpTracker.memWall)
            UserDefaults.standard.set(warmth, forKey: WarmUpTracker.memWarmth)
        }
    }

    /// Oil warmth reached so far in this run, 0...1 (1 = ready).
    var warmth: Double {
        stage == .ready ? 1 : max(0, min(1, soakSeconds / soakTarget))
    }

    private var minTotalSeconds: Double {
        WarmUpTracker.minTotalColdS[profile] * (1 - startCredit)
    }

    private func start(_ v: VehicleData, _ cool: Int, _ now: Int64) {
        engineStartAt = now
        lastUpdate = now
        lastSaveAt = 0
        startCoolant = cool
        coldestIntake = v.intakeAirC
        peakIdleRpm = 0
        readyToGoAt = 0
        readyAt = 0
        samples.removeAll()

        // Coolant alone: 40 °C or less = cold, 80 °C = as warm as coolant can tell (oil may still lag, so 0.8 max).
        let fromCoolant = max(0, min(1, Double(cool - 40) / 40)) * 0.8
        // Previous run seen by the app: full credit for stops up to 10 min, fading to none at 60 min.
        var fromHistory = 0.0
        offMinutes = -1
        let lastWall = UserDefaults.standard.double(forKey: WarmUpTracker.memWall)
        if lastWall > 0 {
            offMinutes = max(0, (Date().timeIntervalSince1970 - lastWall) / 60)
            let fade = offMinutes <= 10 ? 1 : max(0, 1 - (offMinutes - 10) / 50)
            // Only trust it if the coolant agrees the engine is still warm.
            if cool >= 50 { fromHistory = UserDefaults.standard.double(forKey: WarmUpTracker.memWarmth) * fade }
        }
        startCredit = max(fromCoolant, fromHistory)
        hotRestart = startCredit >= 0.5
        soakTarget = targetFor(coldestIntake)
        soakSeconds = startCredit * soakTarget
        instantReady = startCredit >= 0.95 && cool >= WarmUpTracker.tReset
        if instantReady {
            stage = .ready
            readyAt = now
            readyToGoAt = now
        } else {
            stage = .startWait
        }
    }

    /// Changes the warm-up standard; takes effect immediately, also mid-ride.
    func setProfile(_ requested: Int) {
        let p = max(0, min(2, requested))
        guard p != profile else { return }
        profile = p
        if stage != .off {
            let frac = soakTarget > 0 ? soakSeconds / soakTarget : 0
            soakTarget = targetFor(coldestIntake)
            soakSeconds = frac * soakTarget
        }
    }

    private func targetFor(_ intakeC: Int?) -> Double {
        var t = WarmUpTracker.soakBaseS[profile]
        if let c = intakeC {
            if c < 15 { t += WarmUpTracker.soakAddBelow15[profile] }
            else if c < 25 { t += WarmUpTracker.soakAddBelow25[profile] }
        } else {
            t += WarmUpTracker.soakAddBelow25[profile]
        }
        return t
    }

    /// Suggested rev ceiling right now, or nil when fully warm.
    var rpmCap: Int? {
        switch stage {
        case .ready, .off:
            return nil
        case .soaking:
            return 7500
        default:
            if coolant < 40 { return 4000 }
            if coolant < 60 { return 5000 }
            if coolant < 75 { return 6000 }
            return 7000
        }
    }

    /// Estimated seconds until READY assuming normal riding, or -1 when it can't be estimated yet.
    func secondsToReady(now: Int64) -> Int {
        if stage == .ready || stage == .off { return 0 }
        var soakLeft = max(0, soakTarget - soakSeconds)
        let minTotalLeft = max(0, minTotalSeconds - Double(now - engineStartAt) / 1000)
        if coolant >= WarmUpTracker.tReady { return Int(max(soakLeft, minTotalLeft)) }
        if risePerMin <= 0.2 { return -1 }
        let to80 = Double(WarmUpTracker.tReady - coolant) / risePerMin * 60
        // the part of the climb above 70 °C already counts towards the oil soak
        let above70 = Double(WarmUpTracker.tReady - max(coolant, WarmUpTracker.tSoakStart)) / risePerMin * 60
        soakLeft = max(0, soakLeft - above70)
        return Int(max(to80 + soakLeft, minTotalLeft))
    }

    func secondsToGo(now: Int64) -> Int {
        return Int(max(0, (WarmUpTracker.goMaxMs - (now - engineStartAt)) / 1000 + 1))
    }

    /// Overall progress 0...1: the first 60 % is coolant up to 80 °C, the rest is the oil soak.
    var progress: Double {
        if stage == .ready { return 1 }
        let span = Double(max(1, WarmUpTracker.tReady - startCoolant))
        let temp = max(0, min(1, Double(coolant - startCoolant) / span))
        let soak = min(1, soakSeconds / soakTarget)
        return coolant >= WarmUpTracker.tReady ? 0.6 + 0.4 * soak : 0.6 * temp
    }

    private func slopePerMinute() -> Double {
        guard samples.count >= 5, let first = samples.first, let last = samples.last,
              last.t - first.t >= WarmUpTracker.rateMinSpanMs else { return 0 }
        let t0 = first.t
        let n = Double(samples.count)
        var st = 0.0, sy = 0.0
        for p in samples {
            st += Double(p.t - t0) / 60000
            sy += Double(p.c)
        }
        let mt = st / n, my = sy / n
        var num = 0.0, den = 0.0
        for p in samples {
            let d = Double(p.t - t0) / 60000 - mt
            num += d * (Double(p.c) - my)
            den += d * d
        }
        return den > 0 ? num / den : 0
    }
}
