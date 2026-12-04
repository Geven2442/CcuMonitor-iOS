import Foundation
import Security
#if canImport(FoundationModels)
import FoundationModels
#endif

/// AI 助理: the phone's own Apple Intelligence model first (iOS 26+, Apple Intelligence on); when it isn't
/// available the rider may use Google Gemini with their own key. The key stays in this phone's Keychain and goes only
/// to Google, in the x-goog-api-key header. Nothing is sent to the API until the rider agrees to the exact text.
enum AiService {
    enum Route { case local, api }

    struct Answer {
        let text: String
        let route: Route
    }

    enum AiError: LocalizedError {
        case noModel(String)
        case noKey
        case http(Int, String)
        var errorDescription: String? {
            switch self {
            case .noModel(let why): return why
            case .noKey: return "還沒有設定 Gemini API 金鑰"
            case .http(let code, let msg): return "Gemini 回應 \(code)：\(msg)"
            }
        }
    }

    static let system = """
    你是「CCU 監控」app 裡的機車助理，用繁體中文（台灣用語）回答，口氣像懂車的朋友。
    使用者問機車、保養、騎乘的事，就根據附上的車況資料回答；資料裡沒有的就說沒有，不要猜。
    使用者問跟車無關的事，就當一般聊天機器人正常回答。回答簡潔，先講重點。
    涉及安全的事（煞車、輪胎、過熱、故障燈）要提醒找車行確認。
    """

    // MARK: local (Apple Intelligence)

    /// nil = the local model can be used; otherwise why not, in words for the rider.
    static var localUnavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.deviceNotEligible): return "這支 iPhone 不支援 Apple Intelligence"
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence 沒有打開（設定 → Apple Intelligence 與 Siri）"
            case .unavailable(.modelNotReady): return "Apple Intelligence 模型還在下載，晚點再試"
            default: return "手機的本機模型現在不能用"
            }
        }
        return "要 iOS 26 以上才有手機本機模型"
        #else
        return "這個版本沒有包含手機本機模型"
        #endif
    }

    static func askLocal(_ prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if let why = localUnavailableReason { throw AiError.noModel(why) }
            let session = LanguageModelSession(instructions: system)
            let r = try await session.respond(to: prompt)
            return r.content
        }
        #endif
        throw AiError.noModel(localUnavailableReason ?? "手機本機模型不能用")
    }

    // MARK: Gemini API (rider's own key)

    static let model = "gemini-2.5-flash-lite"

    static func askApi(_ prompt: String) async throws -> String {
        guard let key = Keychain.get(), !key.isEmpty else { throw AiError.noKey }
        var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.timeoutInterval = 60
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard code == 200 else {
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? "未知錯誤"
            throw AiError.http(code, String(msg.prefix(200)))
        }
        let parts = (((json?["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
        return text.isEmpty ? "（沒有回答）" : text
    }

    // MARK: what the AI sees

    /// Vehicle context: readings and trip summaries only — no Bluetooth address, location or names.
    static func context(_ d: VehicleData, trips: [Trip]) -> String {
        var s = "【目前車況】"
        if let v = d.odometerKm { s += "\n總里程 \(Int(v)) km" }
        if let v = d.coolantC { s += "\n水溫 \(v)°C" }
        if let v = d.batteryVolts { s += String(format: "\n電瓶 %.1f V", v) }
        if let v = d.engineRpm { s += "\n轉速 \(v) rpm" }
        if let v = d.ltftPct { s += String(format: "\n長期燃油修正 %.1f%%", v) }
        if let v = d.stftPct { s += String(format: "\n短期燃油修正 %.1f%%", v) }
        if let v = d.dtcCount { s += "\n故障碼數量 \(v)" + (d.dtcCode.map { "（代碼 \($0)）" } ?? "") }
        if let v = d.fiLamp { s += "\nFI 燈 " + (v == 0 ? "沒亮" : "亮") }
        if s == "【目前車況】" { s += "\n（現在沒有連上車）" }
        let recent = trips.sorted { $0.startWall > $1.startWall }.prefix(10)
        if !recent.isEmpty {
            let f = DateFormatter()
            f.dateFormat = "M/d HH:mm"
            s += "\n【最近行程】"
            for t in recent {
                s += "\n\(f.string(from: t.startWall))：\(String(format: "%.1f", t.distanceKm)) km，"
                    + "最高 \(t.maxSpeed) km/h、\(t.maxRpm) rpm"
                if t.maxCoolant > 0 { s += "，最高水溫 \(Int(t.maxCoolant))°C" }
                if t.restVolts > 0 { s += String(format: "，靜止電壓 %.1f V", t.restVolts) }
            }
        }
        return s
    }

    static func prompt(question: String, context: String, history: [(String, String)]) -> String {
        var p = context + "\n\n"
        for (q, a) in history.suffix(3) { p += "使用者：\(q)\n助理：\(a.prefix(400))\n" }
        p += "使用者：\(question)"
        return p
    }
}

/// The Gemini key, kept only in this phone's Keychain (not in backups to other devices).
enum Keychain {
    private static let account = "gemini_api_key"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: account,
         kSecAttrService as String: "tw.ccumonitor.ios"]
    }

    static func get() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ key: String?) {
        SecItemDelete(query as CFDictionary)
        guard let key, !key.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(key.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
