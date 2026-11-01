import Foundation
import ActivityKit

/// Live Activity shown on the Lock Screen and in the Dynamic Island while the engine warms up.
/// Compiled into both the app and the widget extension.
struct WarmUpAttributes: ActivityAttributes {

    public struct ContentState: Codable, Hashable {
        /// "startWait", "warming", "soaking" or "ready"
        var stage: String
        var title: String
        var detail: String
        /// Very short text for the compact Dynamic Island, e.g. "≤5000".
        var chip: String
        var rpmCap: Int?
        var coolant: Int
        /// 0...1 — first 60 % is coolant up to 80 °C, the rest is the oil soak.
        var progress: Double
        /// When the countdown reaches zero (nil when it can't be estimated yet).
        var countdownEnd: Date?
    }

    var bikeName: String
}
