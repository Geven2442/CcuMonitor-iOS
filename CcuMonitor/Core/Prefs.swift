import Foundation

/// Settings keys and defaults. Views use the same keys with @AppStorage.
enum Prefs {
    static let monitorOn = "monitor_on"
    static let autoSync = "auto_sync"
    static let fastSync = "fast_sync"
    static let warmLive = "warm_live"
    static let warmProfile = "warm_profile"
    static let warmReadyNotify = "warm_ready_notify"
    static let alertOverrev = "alert_overrev"
    static let alertTemp = "alert_temp"
    static let alertVolt = "alert_volt"
    static let alertOil = "alert_oil"
    static let keepScreenOn = "keep_screen_on"
    static let leanOn = "lean_on"
    static let leanInvert = "lean_invert"
    static let throttleFull = "throttle_full_pct"
    static let bikeName = "bike_name"
    static let tab = "tab"

    static let defaults: [String: Any] = [
        monitorOn: true,
        autoSync: true,
        fastSync: false,
        warmLive: true,
        warmProfile: 1,
        warmReadyNotify: true,
        alertOverrev: true,
        alertTemp: true,
        alertVolt: true,
        alertOil: true,
        keepScreenOn: true,
        leanOn: true,
        leanInvert: false,
        throttleFull: 0.0,
        bikeName: "我的車"
    ]

    static func register() {
        UserDefaults.standard.register(defaults: defaults)
    }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }

    static func set(_ key: String, _ value: Any?) { UserDefaults.standard.set(value, forKey: key) }
}

/// Small text formatters shared by the views and the Live Activity.
enum Fmt {
    /// "45 秒" / "6 分鐘"
    static func human(_ sec: Int) -> String {
        if sec < 60 { return "\(sec) 秒" }
        return "\((sec + 30) / 60) 分鐘"
    }

    /// "m:ss" or "h:mm:ss"
    static func clock(_ sec: Int) -> String {
        let s = max(0, sec)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func minutes(_ sec: Int) -> String {
        if sec < 3600 { return "\(max(1, (sec + 30) / 60)) 分鐘" }
        return "\(sec / 3600) 小時 \((sec % 3600) / 60) 分"
    }

    static func ago(_ ms: Int64) -> String {
        let s = Int(ms / 1000)
        if s < 60 { return "\(s) 秒前" }
        if s < 3600 { return "\(s / 60) 分鐘前" }
        return "\(s / 3600) 小時前"
    }

    static func thousands(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
