import Foundation
import CoreBluetooth
import UIKit
import Combine

/// Joins the BLE link that YamahaMotorOn already holds to the CCU and listens to the same data stream.
///
/// Rules that keep it from disturbing YamahaMotorOn:
///  - never scans and never creates a radio link of its own: it only attaches to a CCU that the system
///    already reports as connected (iOS shares one link between apps);
///  - when it lets go it only cancels its own use of the link; the link stays up for YamahaMotorOn;
///  - it never turns notifications off and never writes anything to the CCU: it only listens.
final class CcuManager: NSObject, ObservableObject {

    static let shared = CcuManager()

    enum Phase {
        case stopped, unauthorized, bluetoothOff, waiting, attaching, listening, receiving
    }

    // published state for the UI
    @Published private(set) var phase: Phase = .stopped
    @Published private(set) var latest = VehicleData()
    @Published private(set) var deviceName: String?
    @Published private(set) var ccuType: CcuProtocol.CcuType = .unknown
    @Published private(set) var frameCount = 0
    @Published private(set) var lastFrameAt: Int64 = 0
    @Published private(set) var lastClockSentAt: Int64 = 0
    @Published private(set) var lastClockOk = true
    @Published private(set) var clockSendCount = 0
    @Published private(set) var tripsVersion = 0
    @Published private(set) var logLines: [String] = []
    /// Bumped every second so time-based text refreshes even without new data.
    @Published private(set) var heartbeat = 0

    let store = RideStore()
    let warmUp = WarmUpTracker()
    let gear = GearEstimator()
    let drive = DriveState()
    /// Times the O2 sensor crossed 0.45 V in the last 20 s of closed-loop running (-1 = not judged yet).
    @Published private(set) var o2Switches = -1
    private var o2Crossings: [Int64] = []
    private var o2Rich: Bool?
    private var closedLoopSince: Int64 = -1
    private(set) lazy var lean = LeanSensor(store: store)
    private(set) lazy var trip = TripRecorder { [weak self] t in self?.saveTrip(t) }
    private lazy var alerts: AlertManager = {
        let a = AlertManager(store: store)
        a.log = { [weak self] in self?.log($0) }
        return a
    }()
    private lazy var liveActivity: WarmUpLiveActivity = {
        let l = WarmUpLiveActivity()
        l.log = { [weak self] in self?.log($0) }
        return l
    }()

    var appActive = true

    private static let searchEveryMs: Int64 = 4000
    private static let restoreId = "tw.ccumonitor.central"
    private static let leanGraceMs: Int64 = 20_000
    private var lastMovingAt: Int64 = -20_000
    private static let attachTimeoutMs: Int64 = 20_000
    private static let unverifiedTimeoutMs: Int64 = 15_000
    private static let idleReleaseMs: Int64 = 60_000
    private static let skipNotCcuMs: Int64 = 120_000
    private static let skipIdleMs: Int64 = 30_000
    private static let skipRetryMs: Int64 = 10_000
    private static let clockSlowMs: Int64 = 60_000
    private static let clockFastMs: Int64 = 5_000

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var ready = false
    private var verified = false
    private var attachedAt: Int64 = 0
    private var lastSearchAt: Int64 = 0
    private var skipUntil: [UUID: Int64] = [:]
    private var timer: Timer?
    private var counter = 0
    private var nextAutoClockAt: Int64 = 0
    private var lastOilCheck: Int64 = 0
    private var lastTick: Int64 = 0
    private var lastStage: WarmUpTracker.Stage = .off
    private let assembler = CcuProtocol.FrameAssembler()

    var isMonitoring: Bool { phase != .stopped }

    var isFresh: Bool {
        phase == .receiving && Mono.nowMs() - lastFrameAt < 5000
    }

    // MARK: - start / stop

    func start() {
        Prefs.set(Prefs.monitorOn, true)
        guard timer == nil else { return }
        log("開始監控")
        UIDevice.current.isBatteryMonitoringEnabled = true
        AlertManager.requestPermission()
        if central == nil {
            // Creating the manager asks for Bluetooth permission the first time.
            // The restore identifier lets iOS relaunch the app in the background for Bluetooth events
            // (not after the user swiped it away). It never starts a connection on its own.
            central = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionRestoreIdentifierKey: CcuManager.restoreId])
        }
        setPhase(.waiting)
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    func stop() {
        Prefs.set(Prefs.monitorOn, false)
        timer?.invalidate()
        timer = nil
        trip.finishAtLastRun()
        lean.stop()
        liveActivity.endNow()
        release(skipMs: 0, why: "停止監控")
        warmUp.stage = .off
        setPhase(.stopped)
    }

    /// The app is being closed: save the trip in progress and let go, without changing the setting.
    func shutdown() {
        timer?.invalidate()
        timer = nil
        trip.finishAtLastRun()
        lean.stop()
        liveActivity.endNow()
        release(skipMs: 0, why: "app 關閉")
    }

    // MARK: - main loop (every second, and on incoming data while in the background)

    private func tick() {
        guard phase != .stopped else { return }
        let now = Mono.nowMs()
        lastTick = now
        heartbeat &+= 1

        guard let central else { return }
        switch central.state {
        case .unauthorized:
            if peripheral != nil { release(skipMs: 0, why: nil) }
            setPhase(.unauthorized)
            return
        case .poweredOff, .unsupported:
            if peripheral != nil { release(skipMs: 0, why: nil) }
            setPhase(.bluetoothOff)
            return
        case .poweredOn:
            break
        default:
            return
        }

        warmUp.setProfile(UserDefaults.standard.integer(forKey: Prefs.warmProfile))
        if now - lastFrameAt > 15_000 { warmUp.stage = .off }
        trip.tick(now: now)
        let streaming = phase == .receiving && now - lastFrameAt < 5000
        // Lean sensors only while moving (plus a short grace at lights): standing still the bike is upright.
        if streaming && (latest.speedKmh ?? 0) >= 3 { lastMovingAt = now }
        if !streaming || !Prefs.bool(Prefs.leanOn) {
            lean.stop()
        } else if now - lastMovingAt < CcuManager.leanGraceMs {
            lean.start()
        } else {
            lean.park()
        }
        if streaming && now - lastOilCheck > 60_000 {
            lastOilCheck = now
            alerts.checkOil(odo: latest.odometerKm)
        }
        updateWarmUpOutputs(now)

        guard peripheral != nil else {
            if now - lastSearchAt >= CcuManager.searchEveryMs {
                lastSearchAt = now
                search()
            }
            return
        }

        if !ready && now - attachedAt > CcuManager.attachTimeoutMs {
            dropAndWait(skipMs: CcuManager.skipRetryMs, why: "加入連線逾時")
            return
        }
        if ready && !verified && now - attachedAt > CcuManager.unverifiedTimeoutMs {
            dropAndWait(skipMs: CcuManager.skipNotCcuMs, why: "這個裝置沒有送出 Yamaha 的資料，略過")
            return
        }
        let lastData = max(lastFrameAt, attachedAt)
        if ready && now - lastData > CcuManager.idleReleaseMs {
            // YamahaMotorOn has probably stopped; let go so we don't hold the link open on our own.
            dropAndWait(skipMs: CcuManager.skipIdleMs, why: "60 秒沒有資料，先放開連線")
            return
        }

        // Automatic sync only once 0x55 real-data frames have shown this is an SCCU1.
    }

    private func updateWarmUpOutputs(_ now: Int64) {
        let stage = warmUp.stage
        let name = UserDefaults.standard.string(forKey: Prefs.bikeName) ?? "我的車"
        // iOS only lets a Live Activity start while the app is open, so when the engine starts with the app in
        // the background, a notification asks to open it (tapping it starts the Live Activity).
        if lastStage == .off && stage != .off && stage != .ready && !appActive && Prefs.bool(Prefs.warmLive) {
            var body = "暖車中，點一下顯示即時進度"
            if let cap = warmUp.rpmCap { body += "（目前上限 \(cap) rpm）" }
            alerts.notify("warmstart", "\(name) 已發動", body)
        }
        liveActivity.update(warmUp, now: now, enabled: Prefs.bool(Prefs.warmLive), bikeName: name,
                            appActive: appActive)
        if stage == .ready && lastStage != .ready && lastStage != .off && !warmUp.hotRestart {
            if Prefs.bool(Prefs.warmReadyNotify) {
                alerts.buzz(times: 2)
                if !appActive {
                    let took = Int((warmUp.readyAt - warmUp.engineStartAt) / 1000)
                    alerts.notify("ready", "可以正常催了", "暖車共 \(took / 60) 分 \(took % 60) 秒 · 水溫 \(warmUp.coolant)°C")
                }
            }
        }
        lastStage = stage
    }

    // MARK: - finding the CCU

    /// Finds a CCU this phone is already connected to (normally through YamahaMotorOn).
    private func search() {
        guard let central, central.state == .poweredOn, peripheral == nil else { return }
        let now = Mono.nowMs()
        skipUntil = skipUntil.filter { $0.value > now }
        let connected = central.retrieveConnectedPeripherals(withServices: [CcuProtocol.nusService])
            .filter { skipUntil[$0.identifier] == nil }
        let pick = connected.first { CcuProtocol.hasCcuName($0.name) } ?? connected.first
        guard let p = pick else {
            setPhase(.waiting)
            return
        }
        attach(p, nameMatches: CcuProtocol.hasCcuName(p.name))
    }

    private func attach(_ p: CBPeripheral, nameMatches: Bool) {
        peripheral = p
        p.delegate = self
        verified = nameMatches
        ready = false
        tx = nil
        attachedAt = Mono.nowMs()
        nextAutoClockAt = 0
        assembler.reset()
        latest = VehicleData()
        o2Switches = -1
        ccuType = .unknown
        warmUp.stage = .off
        deviceName = p.name ?? "CCU"
        log("加入既有連線：\(deviceName ?? "")")
        setPhase(.attaching)
        // The link already exists, so this only registers our app on it.
        central?.connect(p, options: nil)
    }

    /// Lets go of the CCU. Only cancels this app's use of the link; it stays up while YamahaMotorOn uses it.
    private func release(skipMs: Int64, why: String?) {
        if let why { log(why) }
        if let p = peripheral {
            if skipMs > 0 { skipUntil[p.identifier] = Mono.nowMs() + skipMs }
            central?.cancelPeripheralConnection(p)
        }
        peripheral = nil
        tx = nil
        ready = false
        verified = false
    }

    private func dropAndWait(skipMs: Int64, why: String?) {
        release(skipMs: skipMs, why: why)
        lastSearchAt = Mono.nowMs()   // give the link a moment before searching again
        if phase != .stopped { setPhase(.waiting) }
    }

    // MARK: - data

    private func handleFrame(_ f: [UInt8]) {
        let now = Mono.nowMs()
        frameCount += 1
        lastFrameAt = now
        verified = true
        log("← " + CcuProtocol.hex(f), quiet: true)

        let t = CcuProtocol.typeOf(f)
        if t != .unknown && ccuType != t {
            ccuType = t
            log("CCU 類型：\(t.rawValue)")
        }
        if let v = CcuProtocol.decodeVehicle(f, now: Date()) {
            var merged = latest
            merged.merge(v)
            warmUp.update(merged, now: now)
            drive.update(merged, throttleFull: UserDefaults.standard.double(forKey: Prefs.throttleFull))
            if trip.onFrame(merged, now: now, warm: warmUp, lean: Prefs.bool(Prefs.leanOn) ? lean.lean : nil,
                            kind: drive.current) {
                lean.resetTrip()
                alerts.resetSession()
                log("行程開始")
            }
            lean.noteSpeed(merged.speedKmh ?? 0)
            gear.update(merged, now: now)
            trackO2(merged, now: now)
            alerts.onFrame(merged, warm: warmUp, now: now)
            latest = merged
        }
        if phase != .receiving { setPhase(.receiving) }
        // Timers don't run while the app is in the background; the data stream drives the loop instead.
        if now - lastTick >= 1000 { tick() }
    }

    /// A healthy narrow-band O2 sensor flips between lean (< 0.45 V) and rich several times a second.
    private func trackO2(_ v: VehicleData, now: Int64) {
        guard v.fuelSystem == 2, v.isRunning, let volts = v.o2Volts else {
            closedLoopSince = -1
            o2Rich = nil
            return
        }
        if closedLoopSince < 0 { closedLoopSince = now }
        let rich = volts >= 0.45
        if let was = o2Rich, was != rich { o2Crossings.append(now) }
        o2Rich = rich
        o2Crossings.removeAll { now - $0 > 20_000 }
        if now - closedLoopSince >= 20_000 && o2Switches != o2Crossings.count { o2Switches = o2Crossings.count }
    }

    private func saveTrip(_ t: Trip) {
        var t = t
        t.maxLeanLeft = lean.tripMaxLeft
        t.maxLeanRight = lean.tripMaxRight
        store.addTrip(t)
        tripsVersion += 1
        log(String(format: "行程已儲存：%.1f km，%d 分鐘", t.distanceKm, t.durationSec / 60))
    }

    func clearTrips() {
        store.clearTrips()
        tripsVersion += 1
    }

    func deleteTrip(_ t: Trip) {
        store.deleteTrip(id: t.id)
        tripsVersion += 1
    }

    /// Something in the store changed (oil, fuel): refresh the views.
    func storeChanged() {
        tripsVersion += 1
    }

    // MARK: - misc

    private func setPhase(_ p: Phase) {
        if phase != p { phase = p }
    }

    private var lastFrameLogAt: Int64 = 0

    private static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func log(_ msg: String, quiet: Bool = false) {
        // Raw frames arrive ~10 per second; keep one per second so the log stays readable.
        if quiet {
            let now = Mono.nowMs()
            if now - lastFrameLogAt < 1000 { return }
            lastFrameLogAt = now
        }
        logLines.append(CcuManager.timeFmt.string(from: Date()) + "  " + msg)
        if logLines.count > 400 { logLines.removeFirst(logLines.count - 400) }
    }

    var logText: String { logLines.joined(separator: "\n") }
}

// MARK: - CBCentralManagerDelegate

extension CcuManager: CBCentralManagerDelegate {

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // Relaunched in the background by iOS: just look for the CCU again once Bluetooth is on.
        log("系統在背景重新開啟監控")
        lastSearchAt = 0
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            // Tells us when any app connects a CCU-like device to the phone, so we can join right away.
            central.registerForConnectionEvents(options: [.serviceUUIDs: [CcuProtocol.nusService]])
            lastSearchAt = 0
            tick()
        case .unauthorized:
            log("藍牙權限被拒絕：到「設定 → CCU 監控」打開藍牙")
            tick()
        case .poweredOff:
            log("藍牙已關閉")
            tick()
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent,
                        for peripheral: CBPeripheral) {
        guard phase != .stopped else { return }
        if event == .peerConnected && self.peripheral == nil {
            lastSearchAt = Mono.nowMs()
            search()
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral == self.peripheral else { return }
        peripheral.discoverServices([CcuProtocol.nusService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }
        dropAndWait(skipMs: CcuManager.skipRetryMs, why: "加入連線失敗：\(error?.localizedDescription ?? "")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard peripheral == self.peripheral else { return }
        dropAndWait(skipMs: CcuManager.skipRetryMs, why: "CCU 連線已中斷")
    }
}

// MARK: - CBPeripheralDelegate

extension CcuManager: CBPeripheralDelegate {

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == self.peripheral else { return }
        guard error == nil, let nus = peripheral.services?.first(where: { $0.uuid == CcuProtocol.nusService }) else {
            dropAndWait(skipMs: CcuManager.skipNotCcuMs, why: "這個裝置不是 CCU，略過")
            return
        }
        peripheral.discoverCharacteristics([CcuProtocol.nusTx, CcuProtocol.nusRx], for: nus)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral == self.peripheral else { return }
        let chars = service.characteristics ?? []
        guard let rx = chars.first(where: { $0.uuid == CcuProtocol.nusRx }) else {
            dropAndWait(skipMs: CcuManager.skipNotCcuMs, why: "這個裝置不是 CCU，略過")
            return
        }
        tx = chars.first { $0.uuid == CcuProtocol.nusTx }
        // iOS keeps one subscription for all apps: YamahaMotorOn's is already active, this only adds ours.
        peripheral.setNotifyValue(true, for: rx)
        ready = true
        log("已加入，開始旁聽資料")
        setPhase(.listening)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral == self.peripheral, characteristic.uuid == CcuProtocol.nusRx,
              let data = characteristic.value else { return }
        let frames = assembler.push([UInt8](data))
        let dropped = assembler.takeDroppedBytes()
        if dropped > 0 { log("略過 \(dropped) 個不完整的位元組") }
        for f in frames { handleFrame(f) }
    }

}
