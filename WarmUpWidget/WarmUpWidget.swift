import SwiftUI
import WidgetKit
import ActivityKit

@main
struct WarmUpWidgetBundle: WidgetBundle {
    var body: some Widget {
        WarmUpLiveActivityWidget()
    }
}

private enum C {
    static let bg = Color(red: 0x12 / 255, green: 0x15 / 255, blue: 0x1C / 255)
    static let text = Color(red: 0xF2 / 255, green: 0xF4 / 255, blue: 0xF8 / 255)
    static let dim = Color(red: 0x8A / 255, green: 0x93 / 255, blue: 0xA3 / 255)
    static let track = Color(red: 0x24 / 255, green: 0x2A / 255, blue: 0x36 / 255)
    static let temp = Color(red: 0x4F / 255, green: 0xC3 / 255, blue: 0xF7 / 255)
    static let oil = Color(red: 0xFF / 255, green: 0xB7 / 255, blue: 0x4D / 255)
    static let good = Color(red: 0x3D / 255, green: 0xDC / 255, blue: 0x84 / 255)
    static let warn = Color(red: 0xFF / 255, green: 0xB0 / 255, blue: 0x20 / 255)

    static func stageColor(_ s: WarmUpAttributes.ContentState) -> Color {
        switch s.stage {
        case "ready": return good
        case "soaking": return oil
        case "startWait": return warn
        default: return temp
        }
    }

    static func icon(_ s: WarmUpAttributes.ContentState) -> String {
        s.stage == "ready" ? "checkmark.circle.fill" : "thermometer.medium"
    }
}

struct WarmUpLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WarmUpAttributes.self) { context in
            LockScreenView(state: context.state, bikeName: context.attributes.bikeName)
                .activityBackgroundTint(C.bg)
                .activitySystemActionForegroundColor(C.text)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label {
                        Text("\(s.coolant)°C").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                    } icon: {
                        Image(systemName: C.icon(s)).foregroundColor(C.stageColor(s))
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if let cap = s.rpmCap {
                        Text("≤\(cap)").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                            .foregroundColor(C.stageColor(s))
                            .padding(.trailing, 4)
                    } else {
                        Text("OK").font(.system(size: 17, weight: .bold, design: .rounded)).foregroundColor(C.good)
                            .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(s.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Countdown(state: s).font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        SegmentedProgress(progress: s.progress).frame(height: 8)
                        Text(s.detail).font(.system(size: 12)).foregroundColor(C.dim).lineLimit(1)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: C.icon(s)).foregroundColor(C.stageColor(s))
            } compactTrailing: {
                if s.countdownEnd != nil && s.stage != "ready" {
                    Countdown(state: s).font(.system(size: 14, weight: .semibold, design: .rounded))
                        .frame(maxWidth: 48)
                        .foregroundColor(C.stageColor(s))
                } else {
                    Text(s.chip).font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundColor(C.stageColor(s))
                }
            } minimal: {
                Image(systemName: C.icon(s)).foregroundColor(C.stageColor(s))
            }
            .keylineTint(C.stageColor(s))
        }
    }
}

private struct LockScreenView: View {
    var state: WarmUpAttributes.ContentState
    var bikeName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: C.icon(state)).foregroundColor(C.stageColor(state))
                Text(state.title).font(.system(size: 16, weight: .bold)).foregroundColor(C.text).lineLimit(1)
                Spacer()
                Countdown(state: state).font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundColor(C.text)
            }
            SegmentedProgress(progress: state.progress).frame(height: 8)
            HStack {
                Text(state.detail).font(.system(size: 13)).foregroundColor(C.dim).lineLimit(1)
                Spacer()
                Text(bikeName).font(.system(size: 12)).foregroundColor(C.dim)
            }
        }
        .padding(16)
    }
}

/// Countdown to `countdownEnd`, or the chip text when there is no estimate.
private struct Countdown: View {
    var state: WarmUpAttributes.ContentState

    var body: some View {
        if state.stage == "ready" {
            Text("✓").foregroundColor(C.good)
        } else if let end = state.countdownEnd, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text(state.chip).monospacedDigit()
        }
    }
}

/// Two segments like the Android notification: blue = coolant up to 80 °C, amber = oil soak.
private struct SegmentedProgress: View {
    var progress: Double

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let gap: CGFloat = 3
            let tempW = (w - gap) * 0.6
            let oilW = (w - gap) * 0.4
            let p = max(0, min(1, progress))
            HStack(spacing: gap) {
                ZStack(alignment: .leading) {
                    Capsule().fill(C.track)
                    Capsule().fill(C.temp).frame(width: tempW * min(1, p / 0.6))
                }
                .frame(width: tempW)
                ZStack(alignment: .leading) {
                    Capsule().fill(C.track)
                    Capsule().fill(C.oil).frame(width: oilW * max(0, (p - 0.6) / 0.4))
                }
                .frame(width: oilW)
            }
        }
    }
}
