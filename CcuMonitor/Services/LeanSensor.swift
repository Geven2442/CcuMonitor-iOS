import Foundation
import CoreMotion

/// Lean angle of the bike.
///
/// Gravity alone can't see lean in a corner: in a steady turn the bike leans exactly so that gravity plus the
/// centripetal pull points straight down through it, so the phone "feels" upright. What it can see is the turn.
/// With the gyroscope measuring how fast the bike turns about its own upright axis (ω_up) and the CCU giving the
/// road speed v, a coordinated turn obeys sin(lean) = v·ω_up / g. That works with the phone mounted at any angle,
/// needs no zeroing, and ignores pitching over bumps and the roll rate while flicking from side to side.
///
/// Devices without a gyroscope fall back to the old gravity method (needs zeroing, reads low in corners).
final class LeanSensor {

    private static let g = 9.81
    private static let rate = 1.0 / 25          // 25 Hz is plenty and easy on the battery
    private static let upSmooth = 0.15          // accelerometer low-pass against engine vibration
    private static let outSmooth = 0.3
    // Spike guards (a handlebar mount also turns with the steering): see the Android LeanSensor.
    private static let rateSmooth = 0.1         // turn rate smoothed over ~0.4 s
    private static let maxStepDeg = 3.0         // per 40 ms sample = 75°/s, faster than a bike can roll
    private static let maxS = 0.8               // asin(0.8) ≈ 53°, beyond street-tyre grip
    private static let fullSpeedMs = 15 / 3.6   // below this, steering dominates: fade out
    private static let holdSamples = 15         // trip maximum only from leans held 0.6 s
    private var wUpFilt = 0.0
    private var recent: [Double] = []

    private let mm = CMMotionManager()
    private let store: RideStore
    private(set) var running = false

    // gyro method
    private var up = [0.0, 0.0, 0.0]
    private var haveUp = false
    private var gyroBias = 0.0
    private var speedMs = 0.0
    private var speedAt = Date.distantPast

    // fallback
    private var gx = 0.0, gy = 0.0
    private var raw = 0.0

    private var smoothed = 0.0

    /// Current lean in degrees, positive = right. nil when unavailable.
    private(set) var lean: Double?
    private(set) var tripMaxLeft = 0.0
    private(set) var tripMaxRight = 0.0

    init(store: RideStore) {
        self.store = store
    }

    var available: Bool { mm.isDeviceMotionAvailable || mm.isAccelerometerAvailable }

    /// True when the speed + gyroscope method is used (no zeroing needed).
    var usesGyro: Bool { mm.isGyroAvailable && mm.isAccelerometerAvailable }

    func start() {
        guard !running else { return }
        haveUp = false
        wUpFilt = 0
        recent = []
        if usesGyro {
            // Raw accelerometer (not CoreMotion's fused gravity): in a corner it points along the bike's
            // upright axis, which is exactly the axis the turn rate has to be measured about.
            mm.accelerometerUpdateInterval = LeanSensor.rate
            mm.gyroUpdateInterval = LeanSensor.rate
            mm.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let a = data?.acceleration else { return }
                // iOS reports in g with gravity as -1 on the down axis; flip to "up" in m/s².
                self?.onAccel(-a.x * LeanSensor.g, -a.y * LeanSensor.g, -a.z * LeanSensor.g)
            }
            mm.startGyroUpdates(to: .main) { [weak self] data, _ in
                guard let r = data?.rotationRate else { return }
                self?.onGyro(r.x, r.y, r.z)
            }
            running = true
        } else if mm.isDeviceMotionAvailable {
            mm.deviceMotionUpdateInterval = LeanSensor.rate
            mm.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
                guard let g = motion?.gravity else { return }
                self?.handleFallback(x: -g.x, y: -g.y, filtered: true)
            }
            running = true
        } else if mm.isAccelerometerAvailable {
            mm.accelerometerUpdateInterval = LeanSensor.rate
            mm.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
                guard let a = data?.acceleration else { return }
                self?.handleFallback(x: -a.x, y: -a.y, filtered: false)
            }
            running = true
        }
    }

    private func stopUpdates() {
        mm.stopDeviceMotionUpdates()
        mm.stopAccelerometerUpdates()
        mm.stopGyroUpdates()
        running = false
    }

    func stop() {
        if running { stopUpdates() }
        lean = nil
    }

    /// Standing still with the engine on: sensors off to save battery, the bike is upright.
    func park() {
        if running { stopUpdates() }
        smoothed = 0
        lean = 0
    }

    func resetTrip() {
        tripMaxLeft = 0
        tripMaxRight = 0
    }

    /// Fallback method only: takes the current phone angle as upright.
    func zeroHere() {
        store.leanZero = raw
        smoothed = 0
    }

    /// Road speed from the CCU, every frame. Also counts the trip maximum, only while really riding.
    func noteSpeed(_ speedKmh: Int) {
        speedMs = Double(speedKmh) / 3.6
        speedAt = Date()
        // Gyro method: the trip maximum is kept in trackHeld (held leans only).
        guard !gyroPath, let l = lean, speedKmh >= 15, abs(l) <= 65 else { return }
        if l > tripMaxRight { tripMaxRight = l }
        if -l > tripMaxLeft { tripMaxLeft = -l }
    }

    private func onAccel(_ x: Double, _ y: Double, _ z: Double) {
        if !haveUp {
            up = [x, y, z]
            haveUp = true
        } else {
            up[0] += (x - up[0]) * LeanSensor.upSmooth
            up[1] += (y - up[1]) * LeanSensor.upSmooth
            up[2] += (z - up[2]) * LeanSensor.upSmooth
        }
    }

    private func onGyro(_ wx: Double, _ wy: Double, _ wz: Double) {
        guard haveUp else { return }
        gyroPath = true
        let n = (up[0] * up[0] + up[1] * up[1] + up[2] * up[2]).squareRoot()
        guard n > 3 else { return }
        let wUp = (wx * up[0] + wy * up[1] + wz * up[2]) / n
        wUpFilt += (wUp - wUpFilt) * LeanSensor.rateSmooth
        let v = Date().timeIntervalSince(speedAt) > 3 ? 0 : speedMs
        var a = 0.0
        if v < 0.5 {
            gyroBias += (wUp - gyroBias) * 0.02      // learn the gyro's offset while standing
        } else {
            a = LeanSensor.leanFrom(speedMs: v, omegaUp: wUpFilt - gyroBias)
            if v < LeanSensor.fullSpeedMs { a *= v / LeanSensor.fullSpeedMs }
        }
        let step = (a - smoothed) * LeanSensor.outSmooth
        smoothed += max(-LeanSensor.maxStepDeg, min(LeanSensor.maxStepDeg, step))
        lean = smoothed
        trackHeld(v)
    }

    private var gyroPath = false

    /// Trip maximum from leans held for 0.6 s: the smallest same-side reading over the window.
    private func trackHeld(_ v: Double) {
        recent.append(smoothed)
        if recent.count > LeanSensor.holdSamples { recent.removeFirst() }
        guard recent.count == LeanSensor.holdSamples, v >= LeanSensor.fullSpeedMs,
              let lo = recent.min(), let hi = recent.max() else { return }
        if lo > tripMaxRight { tripMaxRight = lo }
        if -hi > tripMaxLeft { tripMaxLeft = -hi }
    }

    /// The physics: lean in degrees (positive = right) from speed and the turn rate about the upright axis.
    static func leanFrom(speedMs: Double, omegaUp: Double) -> Double {
        let s = max(-maxS, min(maxS, speedMs * omegaUp / g))
        // Turning left (counter-clockwise from above) = positive ω_up = leaning left = negative.
        return -asin(s) * 180 / .pi
    }

    private func handleFallback(x: Double, y: Double, filtered: Bool) {
        if filtered {
            gx = x
            gy = y
        } else {
            gx += (x - gx) * 0.1
            gy += (y - gy) * 0.1
        }
        raw = atan2(gx, gy) * 180 / .pi
        let zero = store.leanZero ?? (raw / 90).rounded() * 90
        var a = LeanSensor.wrap(raw - zero)
        if Prefs.bool(Prefs.leanInvert) { a = -a }
        smoothed += (a - smoothed) * 0.35
        lean = smoothed
    }

    private static func wrap(_ d: Double) -> Double {
        var d = d
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        return d
    }
}
