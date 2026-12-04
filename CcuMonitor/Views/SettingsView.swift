import SwiftUI
import ActivityKit

/// 設定: monitoring, clock, warm-up live activity, alerts, display, throttle calibration, help, log.
struct SettingsView: View {
    @EnvironmentObject var m: CcuManager

    @AppStorage(Prefs.warmLive) private var warmLive = true
    @AppStorage(Prefs.warmProfile) private var warmProfile = 1
    @AppStorage(Prefs.warmReadyNotify) private var warmReadyNotify = true
    @AppStorage(Prefs.alertOverrev) private var alertOverrev = true
    @AppStorage(Prefs.alertTemp) private var alertTemp = true
    @AppStorage(Prefs.alertVolt) private var alertVolt = true
    @AppStorage(Prefs.alertOil) private var alertOil = true
    @AppStorage(Prefs.keepScreenOn) private var keepScreenOn = true
    @AppStorage(Prefs.leanOn) private var leanOn = true
    @AppStorage(Prefs.leanInvert) private var leanInvert = false
    @AppStorage(Prefs.throttleFull) private var throttleFull = 0.0
    @AppStorage(Prefs.bikeName) private var bikeName = "我的車"

    @State private var calibrating = false
    @State private var calibrationMax = 0.0
    @State private var calibrationEnds = Date()
    @State private var renaming = false
    @State private var newName = ""
    @State private var showLog = false
    @State private var toast: String?
    @State private var update: UpdateInfo?
    @State private var checking = false
    @AppStorage("ota_auto") private var otaAuto = true
    @AppStorage("ota_last") private var otaLast = 0.0

    var body: some View {
        VStack(spacing: 12) {
            monitorCard
            warmCard
            alertCard
            displayCard
            throttleCard
            aiCard
            updateCard
            helpCard
            logCard
        }
        .task {
            if otaAuto && Date().timeIntervalSince1970 - otaLast > 20 * 3600 { await checkUpdate(manual: false) }
        }
        .alert("車輛名稱", isPresented: $renaming) {
            TextField("例如 MT-15、R15M", text: $newName)
            Button("儲存") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { bikeName = String(n.prefix(16)) }
            }
            Button("取消", role: .cancel) {}
        }
        .alert(toast ?? "", isPresented: Binding(get: { toast != nil }, set: { if !$0 { toast = nil } })) {
            Button("好", role: .cancel) {}
        }
        .onChange(of: m.latest.throttlePercent) { _, new in
            guard calibrating else { return }
            if let t = new { calibrationMax = max(calibrationMax, t) }
        }
        .onChange(of: m.heartbeat) { _, _ in
            if calibrating && Date() >= calibrationEnds { finishCalibration() }
        }
    }

    // MARK: AI

    @State private var editingKey = false
    @State private var keyInput = ""
    @State private var hasKey = Keychain.get() != nil

    private var aiCard: some View {
        Card {
            SectionLabel(text: "AI")
            Text("手機本機模型：" + (AiService.localUnavailableReason.map { "不能用（\($0)）" } ?? "可以用（Apple Intelligence）"))
                .font(.system(size: 14)).foregroundColor(Palette.text).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
            Text("Gemini API 金鑰：" + (hasKey ? "已設定（只存在這支手機）" : "未設定"))
                .font(.system(size: 14)).foregroundColor(Palette.text).padding(.top, 4)
            Button(hasKey ? "更換或刪除金鑰" : "設定 Gemini API 金鑰") { editingKey = true }
                .buttonStyle(PillButtonStyle(primary: false)).padding(.top, 8)
            Text("先用手機本機模型；不能用時才問你要不要用自己的 Gemini 金鑰，送出前會給你看內容。")
                .font(.system(size: 12)).foregroundColor(Palette.faint).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .alert("Gemini API 金鑰", isPresented: $editingKey) {
            SecureField("貼上金鑰", text: $keyInput)
            Button("儲存") {
                Keychain.set(keyInput.trimmingCharacters(in: .whitespacesAndNewlines)); keyInput = ""
                hasKey = Keychain.get() != nil
            }
            Button("刪除金鑰", role: .destructive) { Keychain.set(nil); hasKey = false }
            Button("取消", role: .cancel) { keyInput = "" }
        } message: {
            Text("到 aistudio.google.com 建立。只存在這支手機，只會送給 Google。")
        }
    }

    // MARK: 雲端更新 (via SideStore)

    struct UpdateInfo { let version: String; let build: Int; let notes: String }

    static let sourceURL = "https://github.com/Geven2442/CcuMonitor-iOS/releases/download/latest/source.json"
    static let releasePage = "https://github.com/Geven2442/CcuMonitor-iOS/releases/latest"

    private var installedVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v)（\(b)）"
    }

    /// Reads the SideStore source this app is published in; only the version list is fetched, nothing is sent.
    private func checkUpdate(manual: Bool) async {
        checking = true
        defer { checking = false }
        do {
            guard let url = URL(string: SettingsView.sourceURL) else { return }
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let apps = root["apps"] as? [[String: Any]], let app = apps.first,
                  let versions = app["versions"] as? [[String: Any]], let v = versions.first else {
                if manual { toast = "還沒有發布任何版本" }
                return
            }
            otaLast = Date().timeIntervalSince1970
            let build = Int(v["buildVersion"] as? String ?? "") ?? 0
            let mine = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
            if build > mine {
                update = UpdateInfo(version: v["version"] as? String ?? "", build: build,
                                    notes: v["localizedDescription"] as? String ?? "")
            } else {
                update = nil
                if manual { toast = "已經是最新版 \(installedVersion)" }
            }
        } catch {
            if manual { toast = "檢查失敗：\(error.localizedDescription)" }
        }
    }

    private var updateCard: some View {
        Card {
            SectionLabel(text: "更新")
            if let u = update {
                Text("有新版 \(u.version)（\(u.build)）").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.accent).padding(.top, 6)
                if !u.notes.isEmpty {
                    Text(u.notes).font(.system(size: 12)).foregroundColor(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                }
                Text("打開 SideStore → 我的 App，按 CCU 監控旁的「更新」。").font(.system(size: 12))
                    .foregroundColor(Palette.dim).padding(.top, 4)
                if let sideStore = URL(string: "sidestore://") {
                    Button("打開 SideStore") { UIApplication.shared.open(sideStore) }
                        .buttonStyle(PillButtonStyle(primary: true)).padding(.top, 8)
                }
            }
            Toggle("自動檢查雲端更新（每天一次）", isOn: $otaAuto).toggleStyle(.switch).padding(.top, 8)
            Button(checking ? "檢查中…" : "檢查更新（目前 \(installedVersion)）") {
                Task { await checkUpdate(manual: true) }
            }
            .buttonStyle(PillButtonStyle(primary: false)).disabled(checking).padding(.top, 8)
            Text("在 SideStore 加入來源 \(SettingsView.sourceURL) 就會自動收到更新。只讀取版本清單，不送出任何資料。")
                .font(.system(size: 12)).foregroundColor(Palette.faint).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Palette.accent)
    }

    // MARK: cards

    private var monitorCard: some View {
        Card {
            SectionLabel(text: "監控")
            Text(monitorText).font(.system(size: 14)).foregroundColor(Palette.text).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
            Button(m.isMonitoring ? "停止監控" : "開始監控") {
                if m.isMonitoring { m.stop() } else { m.start() }
            }
            .buttonStyle(PillButtonStyle(primary: !m.isMonitoring))
            .padding(.top, 12)
        }
    }

    private var monitorText: String {
        if !m.isMonitoring { return "監控關閉中。開始後會加入 YamahaMotorOn 的藍牙連線，不會搶連線。" }
        var s = "裝置：" + (m.deviceName ?? "尚未連上")
        if m.ccuType != .unknown { s += "（\(m.ccuType.rawValue)）" }
        if m.frameCount > 0 { s += "\n已收到 \(m.frameCount) 筆資料" }
        return s
    }

    private static let warmHelp = [
        "保守：水溫過 70°C 起算，騎滿約 6–9 分鐘讓機油熱透，發動後至少 8 分鐘。適合天冷、或想最大程度保護引擎。",
        "標準：水溫過 70°C 起算，騎滿約 3.5–5 分鐘，發動後至少 6 分鐘。小排氣量機油約 1 公升，熱得比汽車快，一般天氣用這個就好。",
        "寬鬆：水溫過 70°C 起算，騎滿約 1.5–2 分鐘，發動後至少 4 分鐘。天熱、短程或已經騎過一段時用。"
    ]

    private var warmCard: some View {
        Card {
            SectionLabel(text: "暖車標準")
            Picker("暖車標準", selection: $warmProfile) {
                ForEach(0..<3, id: \.self) { i in Text(WarmUpTracker.profileNames[i]).tag(i) }
            }
            .pickerStyle(.segmented)
            .padding(.top, 8)
            .onChange(of: warmProfile) { _, p in m.warmUp.setProfile(p) }
            Text(SettingsView.warmHelp[max(0, min(2, warmProfile))]
                 + "\n不論哪一種，轉速上限都跟著水溫走（40°C 以下 4,000、80°C 前最多 7,000）。")
                .font(.system(size: 12)).foregroundColor(Palette.dim).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
            SectionLabel(text: "暖車即時動態").padding(.top, 14)
            Toggle("鎖定畫面／動態島顯示暖車進度", isOn: $warmLive).toggleStyle(.switch).padding(.top, 8)
            Toggle("暖好時震動（背景時再發通知）", isOn: $warmReadyNotify).toggleStyle(.switch)
            Text(liveActivityHint).font(.system(size: 12)).foregroundColor(Palette.faint).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Palette.accent)
    }

    private var liveActivityHint: String {
        if !ActivityAuthorizationInfo().areActivitiesEnabled {
            return "即時動態被關閉了：到「設定 → CCU 監控 → 即時動態」打開。"
        }
        return "iOS 只允許 app 在前景時開始即時動態：發動後打開一下 app，之後鎖螢幕也會持續更新。"
    }

    private var alertCard: some View {
        Card {
            SectionLabel(text: "警示")
            Toggle("暖車時超過轉速上限（震動）", isOn: $alertOverrev).toggleStyle(.switch).padding(.top, 8)
            Toggle("水溫過高（105°C 以上）", isOn: $alertTemp).toggleStyle(.switch)
            Toggle("充電電壓異常", isOn: $alertVolt).toggleStyle(.switch)
            Toggle("換機油提醒", isOn: $alertOil).toggleStyle(.switch)
        }
        .tint(Palette.accent)
    }

    private var displayCard: some View {
        Card {
            SectionLabel(text: "顯示")
            Button {
                newName = bikeName
                renaming = true
            } label: {
                HStack {
                    Text("車輛名稱").foregroundColor(Palette.text)
                    Spacer()
                    Text(bikeName).foregroundColor(Palette.cyan)
                }
            }
            .padding(.top, 10)
            Toggle("騎乘時螢幕保持亮著", isOn: $keepScreenOn).toggleStyle(.switch).padding(.top, 8)
            Toggle("壓車角度（用手機感測器）", isOn: $leanOn).toggleStyle(.switch)
            if m.lean.usesGyro {
                Text("用車速和手機陀螺儀算出彎中真正的傾角，不用歸零。手機固定在車上就好，直放、橫放、斜放都可以。只在車子移動時開感測器，停車時自動關掉省電。")
                    .font(.system(size: 12)).foregroundColor(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle("壓車角度左右相反", isOn: $leanInvert).toggleStyle(.switch)
                Button("把目前角度設為直立（歸零）") {
                    if m.isFresh, m.lean.lean != nil {
                        m.lean.zeroHere()
                        toast = "已把目前角度設為直立"
                    } else {
                        toast = "連上車後，把車扶正（不要用側柱）再按"
                    }
                }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 10)
            }
        }
        .tint(Palette.accent)
    }

    private var throttleCard: some View {
        let raw = m.latest.throttlePercent
        return Card {
            SectionLabel(text: "油門全開校正")
            Text(throttleText(raw))
                .font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(calibrateTitle) {
                    startCalibration()
                }
                .buttonStyle(PillButtonStyle(primary: !calibrating))
                .disabled(calibrating)
                if throttleFull > 0 {
                    Button("重設") { throttleFull = 0 }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(.top, 10)
        }
    }

    private var calibrateTitle: String {
        if calibrating { return "轉到底… \(max(0, Int(calibrationEnds.timeIntervalSinceNow.rounded(.up))))" }
        return throttleFull > 0 ? "重新校正" : "校正全開"
    }

    private func throttleText(_ raw: Double?) -> String {
        var s = throttleFull > 0 ? String(format: "已校正：ECU %.0f%% ＝ 100%%", throttleFull)
            : "ECU 原始開度轉到底約 86%，校正後換算成 0–100%"
        if let raw { s += String(format: "\n目前 ECU %.0f%%", raw) }
        if calibrating { s += "\n5 秒內把油門轉到底（建議熄火、鑰匙打開時做）" }
        return s
    }

    private var helpCard: some View {
        Card {
            SectionLabel(text: "說明")
            Text("""
                • 這個 app 不會自己連車：先用 YamahaMotorOn 連上，它再加入同一條藍牙連線旁聽資料。
                • 切到背景會繼續收資料；從多工畫面把 app 滑掉就會停止。
                • 暖車上限是保護引擎的保守建議：水溫 80°C 後再等機油熱透，才建議用到斷油轉速。
                • 油耗來自 ECU 噴油量，加油時填公升數會自動校正。
                """)
                .font(.system(size: 13)).foregroundColor(Palette.dim).padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var logCard: some View {
        Card {
            HStack {
                SectionLabel(text: "通訊紀錄")
                Spacer()
                Button(showLog ? "收起" : "展開") { showLog.toggle() }.foregroundColor(Palette.cyan)
                ShareLink(item: m.logText) { Text("分享").foregroundColor(Palette.cyan) }
                    .padding(.leading, 12)
            }
            if showLog {
                Text(m.logLines.suffix(80).joined(separator: "\n"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(Palette.dim)
                    .textSelection(.enabled)
                    .padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: actions

    private func startCalibration() {
        guard m.isFresh else {
            toast = "連上車、鑰匙打開後再校正"
            return
        }
        calibrating = true
        calibrationMax = m.latest.throttlePercent ?? 0
        calibrationEnds = Date().addingTimeInterval(5)
    }

    private func finishCalibration() {
        calibrating = false
        if calibrationMax >= 40 {
            throttleFull = calibrationMax
            m.log(String(format: "油門全開校正：ECU %.0f%% 記為 100%%", calibrationMax))
            toast = String(format: "完成：%.0f%% 以後顯示為 100%%", calibrationMax)
        } else {
            toast = String(format: "沒偵測到轉到底（最高 %.0f%%），請再試一次", calibrationMax)
        }
    }
}
