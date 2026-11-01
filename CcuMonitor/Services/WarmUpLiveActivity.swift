import Foundation
import ActivityKit
import UIKit

/// Follows the warm-up with a Live Activity (Lock Screen + Dynamic Island).
///
/// iOS only lets an app *start* a Live Activity while it is in the foreground, so it starts when the app is
/// open during a warm-up (or as soon as it's opened). Once started it keeps updating in the background,
/// because the CCU data keeps the app awake.
final class WarmUpLiveActivity {

    private static let updateMs: Int64 = 2000
    private static let readyShowSec: TimeInterval = 10

    private var activity: Activity<WarmUpAttributes>?
    private var engineStartSeen: Int64 = -1
    private var runSkipped = false
    private var lastPush: Int64 = 0
    private var lastStage: WarmUpTracker.Stage = .off
    private var countdownEnd: Date?
    var log: ((String) -> Void)?

    init() {
        // Clear activities left over from a previous run of the app.
        for a in Activity<WarmUpAttributes>.activities {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func update(_ w: WarmUpTracker, now: Int64, enabled: Bool, bikeName: String, appActive: Bool) {
        let stage = w.stage
        defer { lastStage = stage }

        if !enabled || stage == .off {
            endNow()
            return
        }

        if w.engineStartAt != engineStartSeen {
            engineStartSeen = w.engineStartAt
            countdownEnd = nil
            // A warm engine that is ready from the start doesn't need a warm-up activity at all.
            runSkipped = stage == .ready
        }
        if runSkipped { return }

        if stage == .ready {
            if lastStage != .ready, let a = activity {
                let content = ActivityContent(state: state(w, now: now), staleDate: nil)
                Task { await a.end(content, dismissalPolicy: .after(Date().addingTimeInterval(WarmUpLiveActivity.readyShowSec))) }
                activity = nil
            }
            return
        }

        if activity == nil {
            guard appActive, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            do {
                let content = ActivityContent(state: state(w, now: now), staleDate: Date().addingTimeInterval(120))
                activity = try Activity.request(attributes: WarmUpAttributes(bikeName: bikeName),
                                                content: content, pushType: nil)
                lastPush = now
            } catch {
                log?("即時動態無法啟動：\(error.localizedDescription)")
            }
            return
        }

        if stage != lastStage || now - lastPush >= WarmUpLiveActivity.updateMs, let a = activity {
            lastPush = now
            let content = ActivityContent(state: state(w, now: now), staleDate: Date().addingTimeInterval(120))
            Task { await a.update(content) }
        }
    }

    func endNow() {
        guard let a = activity else { return }
        activity = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    private func state(_ w: WarmUpTracker, now: Int64) -> WarmUpAttributes.ContentState {
        let cap = w.rpmCap
        let capText = cap.map { Fmt.thousands($0) + " rpm 以內" } ?? ""
        var title: String
        var detail: String
        var chip: String
        var countdown = -1

        switch w.stage {
        case .startWait:
            countdown = w.secondsToGo(now: now)
            title = "剛發動，等怠速降下來"
            detail = "水溫 \(w.coolant)°C · 起步後先 \(capText)"
            chip = "等\(countdown)s"
        case .warming:
            let est = w.secondsToReady(now: now)
            countdown = est
            title = "暖車中 · \(capText)"
            detail = "水溫 \(w.coolant)°C → \(WarmUpTracker.tReady)°C · "
                + (est > 0 ? "約 \(Fmt.human(est))可正常催" : "騎一下才估得出時間")
            chip = "≤\(cap ?? 0)"
        case .soaking:
            let est = w.secondsToReady(now: now)
            countdown = est
            title = "水溫到了，等機油熱透 · \(capText)"
            detail = "水溫 \(w.coolant)°C · 還要約 \(Fmt.human(max(est, 1)))" + (w.hotRestart ? "（引擎有餘溫）" : "")
            chip = "≤\(cap ?? 0)"
        default:
            let took = Int(max(0, (w.readyAt - w.engineStartAt) / 1000))
            title = "可以正常催了"
            detail = String(format: "水溫 %d°C · 暖車共 %d 分 %02d 秒", w.coolant, took / 60, took % 60)
            chip = "OK"
        }

        if countdown > 0 {
            let target = Date().addingTimeInterval(TimeInterval(countdown))
            // Only move the countdown when the estimate really changes, so it doesn't jitter every update.
            if countdownEnd == nil || abs(target.timeIntervalSince(countdownEnd!)) > 10 { countdownEnd = target }
        } else {
            countdownEnd = nil
        }

        return WarmUpAttributes.ContentState(stage: w.stage.rawValue, title: title, detail: detail, chip: chip,
                                             rpmCap: cap, coolant: w.coolant, progress: w.progress,
                                             countdownEnd: countdownEnd)
    }
}
