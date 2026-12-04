import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var m: CcuManager
    @Environment(\.verticalSizeClass) private var vSize
    @AppStorage(Prefs.tab) private var tab = 0
    @AppStorage(Prefs.keepScreenOn) private var keepScreenOn = true

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            if vSize == .compact {
                RidingView()
            } else {
                VStack(spacing: 0) {
                    HeaderView()
                    TabView(selection: $tab) {
                        page { DashboardView() }
                            .tabItem { Label("儀表", systemImage: "gauge.with.dots.needle.67percent") }.tag(0)
                        page { VehicleView() }
                            .tabItem { Label("車況", systemImage: "wrench.and.screwdriver") }.tag(1)
                        page { TripsView() }
                            .tabItem { Label("紀錄", systemImage: "list.bullet.rectangle") }.tag(2)
                        ChatView()
                            .toolbarBackground(Color(hex: 0x0E1117), for: .tabBar)
                            .toolbarBackground(.visible, for: .tabBar)
                            .tabItem { Label("AI 助理", systemImage: "bubble.left.and.text.bubble.right") }.tag(4)
                        page { SettingsView() }
                            .tabItem { Label("設定", systemImage: "gearshape") }.tag(3)
                    }
                    .tint(Palette.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: m.isFresh) { _, fresh in
            UIApplication.shared.isIdleTimerDisabled = fresh && keepScreenOn
        }
        .onChange(of: keepScreenOn) { _, on in
            UIApplication.shared.isIdleTimerDisabled = m.isFresh && on
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .background(Palette.background)
        .toolbarBackground(Color(hex: 0x0E1117), for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
    }
}

private struct HeaderView: View {
    @EnvironmentObject var m: CcuManager
    @AppStorage(Prefs.bikeName) private var bikeName = "我的車"
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let fresh = m.isFresh
        let info = statusInfo(fresh)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(bikeName)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                    .onTapGesture {
                        newName = bikeName
                        renaming = true
                    }
                Text(subtitle(fresh)).font(.system(size: 12)).foregroundColor(Palette.dim).lineLimit(1)
            }
            Spacer()
            HStack(spacing: 8) {
                Circle().fill(info.0).frame(width: 9, height: 9)
                Text(info.1).font(.system(size: 13, weight: .semibold))
                    .foregroundColor(info.0 == Palette.faint ? Palette.dim : info.0)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Capsule().fill(Palette.card))
            .overlay(Capsule().stroke(Palette.cardStroke, lineWidth: 1))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .alert("車輛名稱", isPresented: $renaming) {
            TextField("例如 MT-15、R15M", text: $newName)
            Button("儲存") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { bikeName = String(n.prefix(16)) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func statusInfo(_ fresh: Bool) -> (Color, String) {
        switch m.phase {
        case .receiving: return fresh ? (Palette.good, "即時連線") : (Palette.warn, "資料暫停")
        case .listening, .attaching: return (Palette.warn, "連線中")
        case .waiting: return (Palette.dim, "等待連線")
        case .unauthorized: return (Palette.bad, "缺少權限")
        case .bluetoothOff: return (Palette.bad, "藍牙關閉")
        case .stopped: return (Palette.faint, "未啟動")
        }
    }

    private func subtitle(_ fresh: Bool) -> String {
        let _ = m.heartbeat
        switch m.phase {
        case .stopped: return "尚未開始監控"
        case .waiting: return "打開 YamahaMotorOn 連上車就會自動加入"
        default:
            var s = m.deviceName ?? "CCU"
            if m.lastFrameAt > 0 && !fresh { s += " · " + Fmt.ago(Mono.nowMs() - m.lastFrameAt) }
            return s
        }
    }
}
