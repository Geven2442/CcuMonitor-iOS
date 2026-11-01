import Foundation
import UserNotifications
import AudioToolbox

/// Vibration and notification warnings while riding.
final class AlertManager {

    private let store: RideStore
    var log: ((String) -> Void)?

    private var overRevSince: Int64 = -1, lastOverRevBuzz: Int64 = 0
    private var hotSince: Int64 = -1, lastHotAlert: Int64 = -1_000_000
    private var lowChargeSince: Int64 = -1, highVoltSince: Int64 = -1, lastVoltAlert: Int64 = -1_000_000
    private var fiAlerted = false

    init(store: RideStore) {
        self.store = store
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func resetSession() {
        fiAlerted = false
        overRevSince = -1
        hotSince = -1
        lowChargeSince = -1
        highVoltSince = -1
    }

    func onFrame(_ v: VehicleData, warm: WarmUpTracker, now: Int64) {
        let rpm = v.engineRpm ?? 0

        // revving past the warm-up ceiling: short double buzz
        if Prefs.bool(Prefs.alertOverrev), let cap = warm.rpmCap, rpm > cap {
            if overRevSince < 0 { overRevSince = now }
            if now - overRevSince > 1500 && now - lastOverRevBuzz > 8000 {
                buzz(times: 2)
                lastOverRevBuzz = now
            }
        } else {
            overRevSince = -1
        }

        // coolant too hot for 10 s
        if Prefs.bool(Prefs.alertTemp), let c = v.coolantC, c >= 105, rpm > 300 {
            if hotSince < 0 { hotSince = now }
            if now - hotSince > 10_000 && now - lastHotAlert > 180_000 {
                notify("temp", "水溫過高 \(c)°C", "找地方停車讓引擎降溫，確認風扇和水箱水量")
                buzz(times: 2)
                lastHotAlert = now
            }
        } else {
            hotSince = -1
        }

        // charging system
        if Prefs.bool(Prefs.alertVolt), let volts = v.batteryVolts, rpm > 2500 {
            if volts < 12.8 {
                if lowChargeSince < 0 { lowChargeSince = now }
            } else {
                lowChargeSince = -1
            }
            if volts > 15.3 {
                if highVoltSince < 0 { highVoltSince = now }
            } else {
                highVoltSince = -1
            }
            if now - lastVoltAlert > 600_000 {
                if lowChargeSince >= 0 && now - lowChargeSince > 30_000 {
                    notify("volt", String(format: "充電電壓偏低 %.1f V", volts),
                           "發動中應該在 13.5 V 以上，可能是整流器、發電機或電瓶問題")
                    lastVoltAlert = now
                } else if highVoltSince >= 0 && now - highVoltSince > 10_000 {
                    notify("volt", String(format: "充電電壓過高 %.1f V", volts), "超過 15 V 會傷電瓶，可能是整流器故障")
                    lastVoltAlert = now
                }
            }
        }

        // FI warning lamp / stored fault
        let fault = (v.fiLamp ?? 0) > 0 || (v.dtcCount ?? 0) > 0
        if fault && !fiAlerted {
            let code = v.dtcCode.flatMap { $0 != 0 ? $0 : nil }
            let what = code.flatMap { DtcTable.describe($0) }
            notify("fi", "引擎故障燈 / 故障碼" + (code.map { " \($0)" } ?? ""),
                   what ?? "打開 app 的「車況」頁查看，建議盡快檢查")
            buzz(times: 3)
            fiAlerted = true
        }
    }

    /// Once a day, when the oil change is close or overdue.
    func checkOil(odo: Double?) {
        guard Prefs.bool(Prefs.alertOil), let left = store.oilRemainingKm(odo: odo), left <= 100 else { return }
        let day = Int(Date().timeIntervalSince1970 / 86_400)
        if store.lastOilAlertDay == day { return }
        store.lastOilAlertDay = day
        notify("oil", left <= 0 ? "該換機油了" : String(format: "再 %.0f km 要換機油", left),
               left <= 0 ? String(format: "已超過 %.0f km", -left) : "設定的間隔是 \(store.oilIntervalKm) km")
    }

    func notify(_ id: String, _ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let req = UNNotificationRequest(identifier: "ccu.\(id)", content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
        log?("警示：\(title)")
    }

    func buzz(times: Int) {
        for i in 0..<times {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(i * 450)) {
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }
}
