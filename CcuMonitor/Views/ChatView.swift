import SwiftUI

/// AI 助理 tab: a plain chat. Local Apple model first; if it can't run, the rider can send this one question to
/// Gemini with their own key, after seeing exactly what will be sent.
struct ChatView: View {
    @EnvironmentObject var m: CcuManager

    struct Msg: Identifiable {
        let id = UUID()
        let mine: Bool
        let text: String
        var badge = ""
    }

    @State private var msgs: [Msg] = []
    @State private var input = ""
    @State private var busy = false
    @State private var pendingQuestion: String?
    @State private var pendingPrompt = ""
    @State private var showConsent = false
    @State private var showKey = false
    @State private var keyText = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(introText).font(.system(size: 12)).foregroundColor(Palette.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(msgs) { bubble($0).id($0.id) }
                        if busy {
                            Text("想一下…").font(.system(size: 14)).foregroundColor(Palette.dim)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: msgs.count) { _, _ in
                    if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            HStack(spacing: 8) {
                TextField("問機車、保養，或隨便聊", text: $input, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.button))
                    .foregroundColor(Palette.text)
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                }
                .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .tint(Palette.accent)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(Palette.background)
        .alert("送給 Google Gemini？", isPresented: $showConsent) {
            Button("送出") { Task { await runApi() } }
            Button("看完整內容") { msgs.append(Msg(mine: false, text: pendingPrompt, badge: "將送出的內容")); showConsent = true }
            Button("取消", role: .cancel) { pendingQuestion = nil }
        } message: {
            Text("手機本機模型不能用（\(AiService.localUnavailableReason ?? "")）。要用你的金鑰把這個問題和車況摘要送給 Google 回答嗎？不含藍牙位址、位置或名字。")
        }
        .alert("Gemini API 金鑰", isPresented: $showKey) {
            SecureField("貼上金鑰", text: $keyText)
            Button("儲存") { Keychain.set(keyText.trimmingCharacters(in: .whitespacesAndNewlines)); keyText = "" }
            Button("刪除金鑰", role: .destructive) { Keychain.set(nil) }
            Button("取消", role: .cancel) { keyText = "" }
        } message: {
            Text("到 aistudio.google.com 建立金鑰。只存在這支手機，只會送給 Google。")
        }
    }

    private var introText: String {
        if let why = AiService.localUnavailableReason {
            return "手機本機模型：不能用（\(why)）。問題會在你同意後改用 Gemini API（自己的金鑰）回答。"
                + (Keychain.get() == nil ? "\n還沒設定金鑰：到「設定 → AI」貼上，或在送出時設定。" : "")
        }
        return "用 iPhone 本機的 Apple Intelligence 回答，資料不離開手機、不用錢。"
    }

    private func bubble(_ x: Msg) -> some View {
        HStack {
            if x.mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 4) {
                if !x.badge.isEmpty {
                    Text(x.badge).font(.system(size: 11)).foregroundColor(Palette.cyan)
                }
                Text(x.text).font(.system(size: 15)).foregroundColor(Palette.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16).fill(x.mine ? Palette.accent.opacity(0.35) : Palette.card))
            if !x.mine { Spacer(minLength: 40) }
        }
    }

    private var history: [(String, String)] {
        var out: [(String, String)] = []
        var q: String?
        for x in msgs where x.badge != "將送出的內容" {
            if x.mine { q = x.text } else if let qq = q { out.append((qq, x.text)); q = nil }
        }
        return out
    }

    private func send() {
        let q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        input = ""
        let p = AiService.prompt(question: q, context: AiService.context(m.latest, trips: m.store.trips()), history: history)
        msgs.append(Msg(mine: true, text: q))
        if AiService.localUnavailableReason == nil {
            busy = true
            Task {
                do {
                    let a = try await AiService.askLocal(p)
                    msgs.append(Msg(mine: false, text: a, badge: "手機本機模型（Apple Intelligence）"))
                } catch {
                    offerApi(q, p, reason: error.localizedDescription)
                }
                busy = false
            }
        } else {
            offerApi(q, p, reason: nil)
        }
    }

    private func offerApi(_ q: String, _ p: String, reason: String?) {
        if let reason { msgs.append(Msg(mine: false, text: "本機模型沒有回答：\(reason)", badge: "")) }
        guard Keychain.get() != nil else {
            msgs.append(Msg(mine: false, text: "要改用 Gemini 回答，先設定你自己的 API 金鑰。"))
            showKey = true
            return
        }
        pendingQuestion = q
        pendingPrompt = p
        showConsent = true
    }

    private func runApi() async {
        guard pendingQuestion != nil else { return }
        busy = true
        do {
            let a = try await AiService.askApi(pendingPrompt)
            msgs.append(Msg(mine: false, text: a, badge: "Google Gemini · \(AiService.model)"))
        } catch {
            msgs.append(Msg(mine: false, text: "失敗：\(error.localizedDescription)"))
        }
        pendingQuestion = nil
        busy = false
    }
}
