import SwiftUI
import AppKit
import Combine
import IOKit.ps

// 数据目录：采集脚本把 Claude / Gemini 额度写到这里
let dataDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".agent-widget")

struct Ring: Identifiable {
    let id: String
    let label: String
    let symbol: String
    let pct: Double?      // 剩余百分比，nil = 还没有数据
    let color: Color
    let sub: String       // 重置倒计时 / 充电状态
}

// 一家一格：5 小时窗口画内圈，一周窗口画外圈；哪个窗口没数据就不画
struct Tile: Identifiable {
    let id: String
    let label: String     // 厂商名，两个窗口都有时用
    let symbol: String
    let color: Color
    let five: Ring?
    let week: Ring?
    var rings: [Ring] { [five, week].compactMap { $0 } }
    var live: [Ring] { rings.filter { $0.pct != nil } }
}

// 下拉里的两组：按量付费的余额、按月给次数的额度（数据来自 balances.json，由 fetcher 写）
struct Balance: Identifiable, Equatable {
    let id: String
    let name: String
    let amount: Double
    let currency: String
    let spend: Bool       // true = 本月已花（Neon），超过阈值才变红；false = 余额，低于阈值变红
    let low: Bool
    var caption = ""      // 一句变化说明（fetcher 推算）
    var bar: Double? = nil
    var rate = ""
    var sort: Double = 999
}
struct Monthly: Identifiable, Equatable {
    let id: String
    let name: String
    let left: Double
    let total: Double
    let reset: Double?
    let low: Bool
    var caption = ""
    var sort: Double = 999
    var frac: Double { total > 0 ? max(0, min(1, left / total)) : 0 }
}

// 下拉里的一张卡片：余额、已花、月额度统一成一种
struct Card: Identifiable, Equatable {
    let id: String
    let name: String
    let value: String
    let sub: String
    let caption: String
    let bar: Double?
    let alert: Bool
    let help: String
    let sort: Double
}

let clay = Color(red: 0.85, green: 0.47, blue: 0.34)     // Claude 陶土橙
let agClay = Color(red: 0.96, green: 0.70, blue: 0.55)   // Antigravity 里的 Claude：浅一档的橙，和 Claude 订阅区分
let geminiBlue = Color(red: 0.30, green: 0.55, blue: 0.96)
let codexSilver = Color(red: 0.86, green: 0.88, blue: 0.92)  // ChatGPT 黑白配色，用浅银灰
let codeSymbol = "chevron.left.forwardslash.chevron.right"
let appleGreen = Color(red: 0.19, green: 0.82, blue: 0.35)
let lowRed = Color(red: 1.0, green: 0.27, blue: 0.23)
let expiredText = "登录过期"
let lostText = "没查到"

// 显示方式：桌面小组件 / 灵动岛 / 只用菜单栏（菜单栏图标三种方式下都在）
enum Mode: String { case desktop, island, menubar }

final class WidgetModel: ObservableObject {
    @Published var tiles: [Tile] = []
    var rings: [Ring] { tiles.flatMap { $0.rings } }
    // 上面那排圆环的宽度：双环格 80、单环格 64，格间距 8，电量后面的分隔线再加 8.5。下拉按它定宽
    var rowWidth: CGFloat {
        let w = tiles.reduce(CGFloat(0)) { $0 + ($1.live.count == 2 ? 80 : 64) }
            + CGFloat(max(0, tiles.count - 1)) * 8
        return w + (tiles.contains { $0.id == "mac" } ? 8.5 : 0)
    }
    var islandTiles: [Tile] { tiles.filter { $0.id != "mac" } }
    @Published var mode: Mode = .desktop
    @Published var balances: [Balance] = []
    @Published var monthly: [Monthly] = []
    @Published var drawerOpen = UserDefaults.standard.bool(forKey: "drawerOpen") {
        didSet { UserDefaults.standard.set(drawerOpen, forKey: "drawerOpen") }
    }
    @Published var extrasUpdated: Double = 0
    // 卡片：快用完的排最前，其余按「还能撑几天」从少到多
    var cards: [Card] {
        let b = balances.map { x in
            Card(id: x.id, name: x.name, value: money(x), sub: "", caption: x.caption, bar: x.bar, alert: x.low,
                 help: [x.spend ? "本计费期已花（估算）" : "余额", x.rate].filter { !$0.isEmpty }.joined(separator: " · "),
                 sort: x.sort)
        }
        let m = monthly.map { x in
            Card(id: x.id, name: x.name, value: "\(Int(x.left))", sub: "/\(Int(x.total))", caption: x.caption,
                 bar: x.frac, alert: x.low, help: "本月剩余次数", sort: x.sort)
        }
        return (b + m).sorted { ($0.alert ? 0 : 1, $0.sort) < ($1.alert ? 0 : 1, $1.sort) }
    }
    var hasExtras: Bool { !balances.isEmpty || !monthly.isEmpty }
    // 菜单栏和灵动岛显示的那一个：取第一个有数据的额度圆环。
    // 有的账号 Anthropic 不返回 5 小时窗口（five_hour 为 null），只取第一个就会一直显示「—」。
    var primary: Ring? {
        rings.first { $0.id != "mac" && $0.pct != nil } ?? rings.first { $0.id != "mac" } ?? rings.first
    }
    private var timer: Timer?

    private var fetchTimer: Timer?
    private var fetching = false

    init() {
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.reload() }
        // 每 5 分钟主动查一次额度（fetcher.py 自己会控制各接口的查询频率）
        runFetcher()
        fetchTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.runFetcher() }
    }

    func runFetcher(force: Bool = false) {
        let script = dataDir.appendingPathComponent("fetcher.py").path
        guard !fetching, FileManager.default.fileExists(atPath: script) else { return }
        fetching = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            p.arguments = force ? [script, "--force"] : [script]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            DispatchQueue.main.async {
                self?.fetching = false
                self?.reload()
            }
        }
    }

    private func readJSON(_ name: String) -> [String: Any]? {
        guard let d = try? Data(contentsOf: dataDir.appendingPathComponent(name)),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o
    }

    private func battery() -> (Double?, Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false) }
        for ps in list {
            if let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
               let cur = d[kIOPSCurrentCapacityKey] as? Int,
               let mx = d[kIOPSMaxCapacityKey] as? Int, mx > 0 {
                let onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                return (Double(cur) * 100 / Double(mx), onAC)
            }
        }
        return (nil, false)
    }

    // 5 小时额度满着时还没开始倒数：有的不给重置时间，有的一直报「5 小时后」，都写「满额」
    private func resetText(_ t: Double?, pct: Double?, fiveHour: Bool) -> String {
        fiveHour && (pct ?? 0) >= 100 ? "满额" : countdown(t)
    }

    private func countdown(_ t: Double?) -> String {
        guard let t else { return "" }
        let s = Int(t - Date().timeIntervalSince1970)
        if s <= 0 { return s < -600 ? lostText : "已重置" }
        let h = s / 3600, m = (s % 3600) / 60
        if h >= 24 { return "\(h / 24)天\(h % 24)时后" }
        if h > 0 { return "\(h)时\(m)分后" }
        return "\(m)分后"
    }

    private func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private func parseDate(_ s: String) -> Double? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)?.timeIntervalSince1970
    }

    // 登录过期由 fetcher 判断，写在 auth.json；过期期间不显示旧数字
    private func loginExpired(_ name: String) -> Bool {
        ((readJSON("auth.json")?[name] as? [String: Any])?["expired"] as? Bool) ?? false
    }

    // 刚过重置时间先当 100%，等下一次查询；过了 10 分钟还没查到新数据，说明查询断了，显示「—」，不猜
    private func remaining(used: Double, reset: Double?) -> Double? {
        guard let reset else { return max(0, 100 - used) }
        let late = Date().timeIntervalSince1970 - reset
        if late > 600 { return nil }
        return late > 0 ? 100 : max(0, 100 - used)
    }

    // Claude：used_percentage + resets_at（Unix 秒）
    private func claudeRing(_ key: String, label: String) -> Ring {
        let w = (readJSON("claude.json")?[key]) as? [String: Any]
        let reset = num(w?["resets_at"])
        var pct: Double? = nil
        if let used = num(w?["used_percentage"]) {
            pct = remaining(used: used, reset: reset)
        }
        if loginExpired("claude") {
            return Ring(id: "c-\(key)", label: label, symbol: "asterisk", pct: nil, color: clay, sub: expiredText)
        }
        return Ring(id: "c-\(key)", label: label, symbol: "asterisk", pct: pct, color: clay,
                    sub: resetText(reset, pct: pct, fiveHour: key == "five_hour"))
    }

    // Antigravity：quota 按桶 ID 存 remaining_fraction / reset_time / reset_in_seconds。
    // 同一份 gemini.json 里既有 Gemini 的桶，也有 Antigravity 里 Claude 的桶，按桶 ID 分开。
    // 实测（Antigravity 2.40.0）：Claude 的桶叫 3p-5h / 3p-weekly，属于「Claude and GPT models」组
    // （组内 Claude Opus 5.5、Claude Sonnet 5.5）；Gemini 的桶叫 gemini-5h / gemini-weekly。
    // 带厂商名的写法留作兜底，以防以后改名。
    private static let agClaudeNames = ["claude", "anthropic", "opus", "sonnet"]
    private func isAGClaude(_ l: String) -> Bool {
        l.hasPrefix("3p-") || WidgetModel.agClaudeNames.contains { l.contains($0) }
    }

    private func geminiRing(match: [String], label: String, id: String) -> Ring {
        // Gemini：优先带 gemini 的桶；兜底时排除 Claude 的桶，免得把 Claude 额度画成 Gemini
        agRing(match: match, label: label, id: id, symbol: "sparkle", color: geminiBlue,
               prefer: { $0.contains("gemini") }, allow: { !self.isAGClaude($0) })
    }

    private func agClaudeRing(match: [String], label: String, id: String) -> Ring {
        agRing(match: match, label: label, id: id, symbol: "asterisk", color: agClay,
               prefer: { self.isAGClaude($0) }, allow: { self.isAGClaude($0) })
    }

    private func agRing(match: [String], label: String, id: String, symbol: String, color: Color,
                        prefer: (String) -> Bool, allow: (String) -> Bool) -> Ring {
        let g = readJSON("gemini.json")
        let updated = num(g?["updated"]) ?? 0
        let quota = (g?["quota"] as? [String: Any]) ?? [:]
        let keys = quota.keys.sorted()
        let pick = keys.first { k in let l = k.lowercased(); return prefer(l) && match.contains { l.contains($0) } }
            ?? keys.first { k in let l = k.lowercased(); return allow(l) && match.contains { l.contains($0) } }
        var pct: Double? = nil
        var reset: Double? = nil
        if let k = pick, let b = quota[k] as? [String: Any] {
            if let f = num(b["remaining_fraction"]) { pct = f * 100 }
            if let e = num(b["reset_epoch"]) { reset = e }
            else if let s = b["reset_time"] as? String { reset = parseDate(s) }
            else if let r = num(b["reset_time"]) { reset = r > 1e12 ? r / 1000 : r }
            else if let r = num(b["reset_in_seconds"]) { reset = updated + r }
            // 本地服务偶尔给出已经过去的重置时间，这时以剩余比例为准，只是不显示倒计时
            if let r = reset, r < Date().timeIntervalSince1970 { reset = nil }
        }
        // 每 5 分钟查一次；半小时没有新数据说明查询断了，不把旧数字当成现在的
        if pct != nil && Date().timeIntervalSince1970 - updated > 1800 {
            return Ring(id: id, label: label, symbol: symbol, pct: nil, color: color, sub: lostText)
        }
        return Ring(id: id, label: label, symbol: symbol, pct: pct, color: color,
                    sub: resetText(reset, pct: pct, fiveHour: id.hasSuffix("5h")))
    }

    // Codex（ChatGPT）：格式同 Claude；没有 codex.json 或该窗口不存在（免费账号可能只有一个窗口）就不显示
    private func codexRing(_ key: String, label: String) -> Ring? {
        guard let w = (readJSON("codex.json")?[key]) as? [String: Any], let used = num(w["used_percentage"]) else { return nil }
        let reset = num(w["resets_at"])
        if loginExpired("codex") {
            return Ring(id: "x-\(key)", label: label, symbol: codeSymbol, pct: nil, color: codexSilver, sub: expiredText)
        }
        let pct = remaining(used: used, reset: reset)
        return Ring(id: "x-\(key)", label: label, symbol: codeSymbol,
                    pct: pct, color: codexSilver, sub: resetText(reset, pct: pct, fiveHour: key == "five_hour"))
    }

    // 显示哪几家：~/.agent-widget/config.json 写 {"show": ["mac", "claude", "codex"]} 可以手动指定（按写的顺序）；
    // 没有这个文件就自动：哪家有数据显示哪家，再加上 Mac 电量。一家数据都没有（刚装好）就三家都显示“—”。
    func reload() {
        let (bat, onAC) = battery()
        let macRing = Ring(id: "mac", label: "Mac", symbol: onAC ? "bolt.fill" : "laptopcomputer", pct: bat, color: appleGreen, sub: onAC ? "充电中" : "")
        let mac = Tile(id: "mac", label: "Mac", symbol: macRing.symbol, color: appleGreen, five: nil, week: macRing)
        let claude = Tile(id: "claude", label: "Claude", symbol: "asterisk", color: clay,
                          five: claudeRing("five_hour", label: "Claude 5h"), week: claudeRing("seven_day", label: "Claude 7天"))
        let gemini = Tile(id: "gemini", label: "Gemini", symbol: "sparkle", color: geminiBlue,
                          five: geminiRing(match: ["5h", "five"], label: "Gemini 5h", id: "g-5h"),
                          week: geminiRing(match: ["week", "7d"], label: "Gemini 周", id: "g-week"))
        let agClaude = Tile(id: "agclaude", label: "AG", symbol: "asterisk", color: agClay,
                            five: agClaudeRing(match: ["5h", "five"], label: "AG 5h", id: "ac-5h"),
                            week: agClaudeRing(match: ["week", "7d"], label: "AG 周", id: "ac-week"))
        let codex = Tile(id: "codex", label: "Codex", symbol: codeSymbol, color: codexSilver,
                         five: codexRing("five_hour", label: "Codex 5h"), week: codexRing("weekly", label: "Codex 周"))
        let groups: [String: Tile] = ["claude": claude, "gemini": gemini, "agclaude": agClaude, "codex": codex]
        let all = ["claude", "gemini", "agclaude", "codex"]
        let want = ((readJSON("config.json")?["show"] as? [String]) ?? []).map { $0.lowercased() }
        var order = want.filter { groups[$0] != nil }
        var showMac = want.contains("mac")
        if order.isEmpty && !showMac {
            showMac = true
            // 登录过期、查询断了的那家也要留着，不然看不到提示
            order = all.filter { k in groups[k]?.rings.contains { $0.pct != nil || $0.sub == expiredText || $0.sub == lostText } ?? false }
            if order.isEmpty { order = all }
        }
        tiles = (showMac ? [mac] : []) + order.compactMap { groups[$0] }
        loadExtras()
    }

    // 余额低于阈值、月额度剩余低于百分比，就标成 low（下拉里变红）
    private func loadExtras() {
        let d = readJSON("balances.json") ?? [:]
        let alerts = (readJSON("config.json")?["alerts"] as? [String: Any]) ?? [:]
        let pct = num(alerts["monthly_pct"]) ?? 20
        let b: [Balance] = ((d["balances"] as? [[String: Any]]) ?? []).compactMap { x in
            guard let id = x["id"] as? String, let amt = num(x["amount"]) else { return nil }
            let spend = (x["spend"] as? Bool) ?? false
            let proj = num(x["proj"]) ?? amt
            let over = num(alerts[id]).map { spend ? max(amt, proj) > $0 : amt < $0 } ?? false
            return Balance(id: id, name: (x["name"] as? String) ?? id, amount: amt,
                           currency: (x["currency"] as? String) ?? "", spend: spend,
                           low: over || ((x["soon"] as? Bool) ?? false),
                           caption: (x["caption"] as? String) ?? "", bar: num(x["bar"]),
                           rate: (x["rate"] as? String) ?? "", sort: num(x["sort"]) ?? 999)
        }
        let m: [Monthly] = ((d["monthly"] as? [[String: Any]]) ?? []).compactMap { x in
            guard let id = x["id"] as? String, let left = num(x["left"]), let total = num(x["total"]), total > 0
            else { return nil }
            return Monthly(id: id, name: (x["name"] as? String) ?? id, left: left, total: total,
                           reset: num(x["reset_epoch"]),
                           low: left / total * 100 < pct || ((x["soon"] as? Bool) ?? false),
                           caption: (x["caption"] as? String) ?? "", sort: num(x["sort"]) ?? 999)
        }
        if b != balances { balances = b }
        if m != monthly { monthly = m }
        let u = num(d["updated"]) ?? 0
        if u != extrasUpdated { extrasUpdated = u }
    }
}

struct RingView: View {
    let r: Ring
    var tint: Color {
        guard let p = r.pct else { return .clear }
        return p <= 20 ? lowRed : r.color
    }
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.13), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat((r.pct ?? 0) / 100))
                    .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: r.pct)
                Image(systemName: r.symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 54)
            Text(r.pct.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text(r.label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
            Text(r.sub)
                .font(.system(size: 9, weight: r.sub == expiredText ? .semibold : .regular))
                .foregroundStyle(r.sub == expiredText ? lowRed : .white.opacity(0.42))
                .lineLimit(1)
                .frame(height: 11)
        }
        .frame(width: 64)
    }
}

// 内圈（5 小时）用同色系浅一档，和外圈（一周）分开；红色告警不变浅
func lighter(_ c: Color) -> Color {
    let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
    let k = 0.45
    return Color(red: n.redComponent + (1 - n.redComponent) * k,
                 green: n.greenComponent + (1 - n.greenComponent) * k,
                 blue: n.blueComponent + (1 - n.blueComponent) * k)
}

// 同心双环：外圈一周，内圈 5 小时；数字和倒计时都按「5h · 周」的顺序写
struct DualRingView: View {
    let label: String
    let symbol: String
    let five: Ring
    let week: Ring
    func tint(_ r: Ring) -> Color {
        guard let p = r.pct else { return .clear }
        return p <= 20 ? lowRed : r.color
    }
    func light(_ c: Color) -> Color { lighter(c) }
    func arc(_ r: Ring, width: CGFloat, lighter: Bool = false) -> some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.13), lineWidth: width)
            Circle()
                .trim(from: 0, to: CGFloat((r.pct ?? 0) / 100))
                .stroke(lighter && (r.pct ?? 0) > 20 ? light(tint(r)) : tint(r),
                        style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.6), value: r.pct)
        }
    }
    func n(_ r: Ring) -> String { r.pct.map { "\(Int($0.rounded()))" } ?? "—" }
    // 倒计时去掉「后」字才放得下两个；某个窗口没给重置时间写「—」，两个都没有就空着
    func short(_ r: Ring) -> String { r.sub.hasSuffix("后") ? String(r.sub.dropLast()) : r.sub }
    var resets: String {
        let a = short(five), b = short(week)
        if a.isEmpty && b.isEmpty { return "" }
        return "\(a.isEmpty ? "—" : a) · \(b.isEmpty ? "—" : b)"
    }
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                arc(week, width: 6).frame(width: 54, height: 54)
                arc(five, width: 5, lighter: true).frame(width: 36, height: 36)
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 54, height: 54)
            Text("\(n(five)) · \(n(week))%")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text("\(label) 5h·周")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
            Text(resets)
                .font(.system(size: 9))
                .foregroundStyle(.white.opacity(0.42))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(height: 11)
        }
        .frame(width: 80)
    }
}

// 一家一格：两个窗口都有数据画双环，只有一个画单环，都没有画空环
struct TileView: View {
    let t: Tile
    var body: some View {
        let live = t.live
        if live.count == 2, let f = t.five, let w = t.week {
            DualRingView(label: t.label, symbol: t.symbol, five: f, week: w)
        } else if let r = live.first {
            RingView(r: r)
        } else {
            RingView(r: Ring(id: t.id, label: t.label, symbol: t.symbol, pct: nil, color: t.color,
                             sub: t.week?.sub ?? t.five?.sub ?? ""))
        }
    }
}

// 可点区域：小组件在界面收到鼠标之前就把按下当拖动接走了，
// 放在这块原生小视图上的点击会被放行（见 AppDelegate.isClickZone），其余地方照旧能拖
final class ClickZoneView: NSView {
    var action: () -> Void = {}
    override func mouseDown(with event: NSEvent) { action() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
struct ClickZone: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> ClickZoneView { let v = ClickZoneView(); v.action = action; return v }
    func updateNSView(_ v: ClickZoneView, context: Context) { v.action = action }
}

func shortReset(_ t: Double?) -> String {
    guard let t else { return "—" }
    let s = Int(t - Date().timeIntervalSince1970)
    if s <= 0 { return "已重置" }
    if s >= 86400 { return "\(Int((Double(s) / 86400).rounded()))天" }
    return "\(max(1, s / 3600))时"
}

func money(_ b: Balance) -> String {
    let v = b.amount
    return b.currency + (abs(v) >= 100 ? String(format: "%.0f", v) : String(format: "%.2f", v))
}

// 下拉：一组小卡片，列数跟着上面那排圆环的宽度走；最紧张的在最前
struct CardView: View {
    let c: Card
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(c.name).font(.system(size: 9.5)).foregroundStyle(Color.white.opacity(0.62)).lineLimit(1)
            (Text(verbatim: c.value).font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundColor(c.alert ? lowRed : .white)
             + Text(verbatim: c.sub).font(.system(size: 8.5)).foregroundColor(Color.white.opacity(0.42)))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    if let f = c.bar {
                        Capsule().fill(c.alert ? lowRed : Color.white.opacity(0.8))
                            .frame(width: max(3, g.size.width * f))
                    }
                }
            }
            .frame(height: 3)
            Text(c.caption)
                .font(.system(size: 9))
                .foregroundStyle(c.alert ? lowRed.opacity(0.9) : Color.white.opacity(0.42))
                .lineLimit(1).minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 6).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(c.alert ? lowRed.opacity(0.45) : Color.clear, lineWidth: 0.6))
        .help(c.help)
    }
}

struct DrawerView: View {
    @ObservedObject var model: WidgetModel
    // 列数按上面那排圆环的宽度算
    var columns: Int { max(2, min(4, Int((model.rowWidth + 6) / 78))) }
    var ago: String {
        guard model.extrasUpdated > 0 else { return "" }
        let m = Int(Date().timeIntervalSince1970 - model.extrasUpdated) / 60
        return m < 1 ? "刚刚更新" : m < 60 ? "\(m) 分钟前更新" : "\(m / 60) 小时前更新"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("余额与额度").font(.system(size: 9, weight: .medium)).foregroundStyle(Color.white.opacity(0.5))
                Spacer()
                Text(ago).font(.system(size: 9)).foregroundStyle(Color.white.opacity(0.35))
            }
            .padding(.horizontal, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
                ForEach(model.cards) { CardView(c: $0) }
            }
        }
        .frame(width: max(model.rowWidth, 160))   // 和圆环同宽、左右对齐；灵动岛里不会贴边
    }
}

// 底部：正中一个小箭头，点开 / 收起下拉。设置从右键菜单进
struct HandleView: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        ZStack {
            HStack {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(model.drawerOpen ? 180 : 0))
            }
            .foregroundStyle(Color.white.opacity(0.45))
            .frame(width: 48, height: 14)
            .contentShape(Rectangle())
            .overlay(ClickZone { withAnimation(.easeOut(duration: 0.2)) { model.drawerOpen.toggle() } })
            .help(model.drawerOpen ? "收起" : "余额与月额度")
        }
        .frame(height: 14)
    }
}

// 一整块：圆环 + 下拉 + 底部箭头。桌面小组件、灵动岛展开、菜单栏弹窗共用
struct PanelView: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        VStack(spacing: 0) {
            RingsRow(model: model)
            if model.hasExtras {
                if model.drawerOpen {
                    Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5).padding(.top, 10)
                    DrawerView(model: model).padding(.top, 8).transition(.opacity)
                }
                HandleView(model: model).padding(.top, 4)
            }
        }
    }
}

// 一排圆环：桌面小组件、灵动岛展开、菜单栏弹窗共用
struct RingsRow: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        HStack(spacing: 8) {
            ForEach(model.tiles) { r in
                TileView(t: r)
                if r.id == "mac" {
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 0.5, height: 70)
                }
            }
        }
    }
}

func controller() -> AppDelegate? { NSApp.delegate as? AppDelegate }

// 右键菜单（桌面小组件、灵动岛共用）
struct ModeMenuItems: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        Button("立即刷新") { model.runFetcher(force: true) }
        Button("设置…") { controller()?.openSettings() }
        Divider()
        if model.mode != .desktop { Button("显示桌面小组件") { controller()?.setMode(.desktop) } }
        if model.mode != .island { Button("灵动岛模式") { controller()?.setMode(.island) } }
        if model.mode != .menubar { Button("只用菜单栏（隐藏桌面小组件）") { controller()?.setMode(.menubar) } }
        Divider()
        Button("退出小组件") { NSApp.terminate(nil) }
    }
}

struct WidgetView: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        PanelView(model: model)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, model.hasExtras ? 4 : 16)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color(white: 0.11).opacity(0.94))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
            )
            .contextMenu { ModeMenuItems(model: model) }
    }
}

// ───────── 灵动岛 ─────────

// 一块屏幕顶部的几何信息：有刘海就贴着刘海，没有就在菜单栏正中
struct TopGeo {
    var notchWidth: CGFloat   // 0 = 没有刘海
    var barHeight: CGFloat    // 刘海 / 菜单栏高度
    var centerX: CGFloat
    var top: CGFloat
}

func topGeo(_ s: NSScreen) -> TopGeo {
    let f = s.frame
    if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
        // 只用左右两块的宽度来算刘海，不依赖这两块矩形用的是哪种坐标
        let notch = max(0, f.width - l.width - r.width)
        return TopGeo(notchWidth: notch, barHeight: s.safeAreaInsets.top,
                      centerX: f.minX + l.width + notch / 2, top: f.maxY)
    }
    var bar = f.maxY - s.visibleFrame.maxY          // 菜单栏高度（菜单栏设成自动隐藏时是 0）
    if bar < 20 || bar > 44 { bar = max(24, NSStatusBar.system.thickness) }
    return TopGeo(notchWidth: 0, barHeight: bar, centerX: f.midX, top: f.maxY)
}

func displayID(_ s: NSScreen) -> UInt32? {
    (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
}

final class IslandState: ObservableObject {
    @Published var expanded = false
    @Published var notchWidth: CGFloat = 0
    @Published var barHeight: CGFloat = 30
    @Published var rowSize: CGSize = .zero     // 一排圆环的大小
    @Published var miniWidth: CGFloat = 0      // 收起时一排小圆环的宽度（无刘海）
    @Published var sideWidth: CGFloat = 62     // 有刘海时左右各一块的宽度

    var collapsedSize: CGSize {
        notchWidth > 0 ? CGSize(width: notchWidth + 2 * sideWidth, height: barHeight)
                       : CGSize(width: max(116, miniWidth + 28), height: barHeight)
    }
    var expandedSize: CGSize {
        CGSize(width: max(rowSize.width + 36, collapsedSize.width),
               height: barHeight + rowSize.height + 18)
    }

    var shape: UnevenRoundedRectangle {
        let radius: CGFloat = expanded ? 26 : min(14, barHeight / 2)
        return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
    }

    // 屏幕坐标从左下起算，SwiftUI 的圆角路径从左上起算。
    func contains(_ mouse: NSPoint, in rect: NSRect) -> Bool {
        let point = CGPoint(x: mouse.x - rect.minX, y: rect.maxY - mouse.y)
        let bounds = CGRect(origin: .zero, size: rect.size)
        return bounds.contains(point) && shape.path(in: bounds).contains(point)
    }
}

// 收起时的小圆环
struct MiniRing: View {
    let r: Ring?
    var body: some View {
        let p = r?.pct ?? 0
        let tint: Color = (r?.pct ?? 100) <= 20 ? lowRed : (r?.color ?? .white)
        ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(p / 100))
                .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: r?.symbol ?? "circle").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
        }
        .frame(width: 16, height: 16)
    }
}

// 灵动岛收起时的一家：两个窗口都有数据画小同心圆（外圈周、内圈 5h），否则画单个小圆环；
// 旁边的数字取两个窗口里更低的那个，也就是先用完的那个
struct MiniTileView: View {
    let t: Tile
    func arc(_ r: Ring, width: CGFloat, size: CGFloat, inner: Bool) -> some View {
        let p = r.pct ?? 0
        let base: Color = p <= 20 ? lowRed : r.color
        return ZStack {
            Circle().stroke(Color.white.opacity(0.2), lineWidth: width)
            Circle().trim(from: 0, to: CGFloat(p / 100))
                .stroke(inner && p > 20 ? lighter(base) : base, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
    }
    var body: some View {
        let live = t.live
        let low = live.compactMap { $0.pct }.min()
        HStack(spacing: 4) {
            if live.count == 2, let f = t.five, let w = t.week {
                ZStack {
                    arc(w, width: 2.5, size: 16, inner: false)
                    arc(f, width: 2, size: 8.5, inner: true)
                }
                .frame(width: 16, height: 16)
            } else {
                MiniRing(r: live.first ?? Ring(id: t.id, label: t.label, symbol: t.symbol, pct: nil, color: t.color, sub: ""))
            }
            let expired = t.rings.contains { $0.sub == expiredText }
            Text(expired ? "过期" : low.map { "\(Int($0.rounded()))" } ?? "—")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(expired || (low ?? 100) <= 20 ? lowRed : .white)
                .fixedSize()
        }
    }
}

struct MiniRow: View {
    let tiles: [Tile]
    var body: some View {
        HStack(spacing: 10) { ForEach(tiles) { MiniTileView(t: $0) } }.fixedSize()
    }
}

struct IslandView: View {
    @ObservedObject var model: WidgetModel
    @ObservedObject var st: IslandState

    var pctText: String { model.primary?.pct.map { "\(Int($0.rounded()))%" } ?? "—" }

    var body: some View {
        let size = st.expanded ? st.expandedSize : st.collapsedSize
        let shape = st.shape
        ZStack(alignment: .top) {
            shape.fill(Color.black)
            if st.expanded {
                VStack(spacing: 0) {
                    Color.clear.frame(height: st.barHeight)
                    PanelView(model: model).padding(.top, 4)
                }
            } else {
                collapsed
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contextMenu { ModeMenuItems(model: model) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder var collapsed: some View {
        let text = Text(pctText)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
        let ai = model.islandTiles
        if ai.isEmpty {
            // 没有任何一家（只开了电量）：沿用原来的一个圆环加数字
            HStack(spacing: 7) { MiniRing(r: model.primary); text }
                .frame(height: st.barHeight)
        } else if st.notchWidth > 0 {
            // 有刘海：前一半在刘海左边，后一半在右边
            let half = (ai.count + 1) / 2
            HStack(spacing: 0) {
                MiniRow(tiles: Array(ai.prefix(half))).frame(width: st.sideWidth)
                Spacer(minLength: st.notchWidth)
                MiniRow(tiles: Array(ai.dropFirst(half))).frame(width: st.sideWidth)
            }
            .frame(height: st.barHeight)
        } else {
            MiniRow(tiles: ai).frame(height: st.barHeight)
        }
    }
}

// 灵动岛窗口：不抢焦点的面板
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // 系统默认会把窗口挪到菜单栏下面，灵动岛要贴着屏幕最顶上
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// ───────── 记住模式和位置：~/.agent-widget/mac_position.json ─────────

struct Prefs {
    var mode: Mode = .desktop
    var x: Double? = nil        // 桌面小组件左上角（屏幕坐标，左下为原点）
    var y: Double? = nil
    var screen: UInt32? = nil   // 灵动岛在哪块屏幕

    static let url = dataDir.appendingPathComponent("mac_position.json")
    static func load() -> Prefs? {
        guard let d = try? Data(contentsOf: url),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        var p = Prefs()
        p.mode = Mode(rawValue: (o["mode"] as? String) ?? "") ?? .desktop
        p.x = (o["x"] as? NSNumber)?.doubleValue
        p.y = (o["y"] as? NSNumber)?.doubleValue
        p.screen = (o["screen"] as? NSNumber)?.uint32Value
        return p
    }
    func save() {
        var o: [String: Any] = ["mode": mode.rawValue]
        if let x, let y { o["x"] = (x * 10).rounded() / 10; o["y"] = (y * 10).rounded() / 10 }
        if let screen { o["screen"] = screen }
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: Prefs.url, options: .atomic)
        }
    }
}

// ───────── 菜单栏弹窗 ─────────

struct PopoverView: View {
    @ObservedObject var model: WidgetModel
    var body: some View {
        VStack(spacing: 12) {
            PanelView(model: model)
            HStack(spacing: 8) {
                Picker("", selection: Binding(get: { model.mode }, set: { controller()?.setMode($0) })) {
                    Text("桌面").tag(Mode.desktop)
                    Text("灵动岛").tag(Mode.island)
                    Text("只用菜单栏").tag(Mode.menubar)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer(minLength: 0)
                Button { model.runFetcher(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .help("立即刷新")
                Button { controller()?.openSettings() } label: { Image(systemName: "gearshape") }
                    .help("设置")
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                    .help("退出小组件")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
    }
}

// ───────── 设置窗口 ─────────

// 读写 ~/.agent-widget/config.json，只改这里管的几项，其余原样保留
final class SettingsStore: ObservableObject {
    static let groups: [(String, String)] = [("mac", "电量"), ("claude", "Claude"), ("gemini", "Gemini"),
                                             ("agclaude", "AG（Antigravity 里的 Claude）"), ("codex", "Codex")]
    @Published var auto = true
    @Published var show: Set<String> = []
    @Published var alerts: [String: Double] = [:]
    @Published var monthlyPct: Double = 20
    @Published var interval: Double = 30
    @Published var secretsDir = ""
    private var url: URL { dataDir.appendingPathComponent("config.json") }

    init() {
        let o = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]) ?? [:]
        let list = ((o["show"] as? [String]) ?? []).map { $0.lowercased() }
        auto = list.isEmpty
        show = Set(list.isEmpty ? SettingsStore.groups.map { $0.0 } : list)
        let a = (o["alerts"] as? [String: Any]) ?? [:]
        for (k, v) in a where k != "monthly_pct" { if let d = (v as? NSNumber)?.doubleValue { alerts[k] = d } }
        monthlyPct = (a["monthly_pct"] as? NSNumber)?.doubleValue ?? 20
        interval = (o["balance_interval_min"] as? NSNumber)?.doubleValue ?? 30
        secretsDir = (o["secrets_dir"] as? String) ?? ""
    }

    func save() {
        var o = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]) ?? [:]
        if auto { o.removeValue(forKey: "show") }
        else { o["show"] = SettingsStore.groups.map { $0.0 }.filter { show.contains($0) } }
        var a: [String: Any] = alerts.mapValues { $0 }
        a["monthly_pct"] = monthlyPct
        o["alerts"] = a
        o["balance_interval_min"] = Int(interval)
        if secretsDir.isEmpty { o.removeValue(forKey: "secrets_dir") } else { o["secrets_dir"] = secretsDir }
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: url, options: .atomic)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: WidgetModel
    @StateObject var st = SettingsStore()
    func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { st.show.contains(id) },
                set: { if $0 { st.show.insert(id) } else { st.show.remove(id) }; apply() })
    }
    func apply() { st.save(); model.reload() }
    var body: some View {
        Form {
            Section("显示哪几家") {
                Toggle("自动：哪家有数据就显示哪家，再加电量", isOn: Binding(get: { st.auto }, set: { st.auto = $0; apply() }))
                ForEach(SettingsStore.groups, id: \.0) { g in
                    Toggle(g.1, isOn: binding(g.0)).disabled(st.auto)
                }
            }
            Section("显示方式") {
                Picker("", selection: Binding(get: { model.mode }, set: { controller()?.setMode($0) })) {
                    Text("桌面").tag(Mode.desktop)
                    Text("灵动岛").tag(Mode.island)
                    Text("只用菜单栏").tag(Mode.menubar)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            Section("余额低于多少变红（Neon 本月花费是高于多少变红）") {
                ForEach(model.balances) { b in
                    HStack {
                        Text(b.spend ? "\(b.name)（高于）" : b.name)
                        Spacer()
                        Text(b.currency).foregroundStyle(.secondary)
                        TextField("", value: Binding(get: { st.alerts[b.id] ?? 0 },
                                                     set: { st.alerts[b.id] = $0; apply() }), format: .number)
                            .frame(width: 70).multilineTextAlignment(.trailing)
                    }
                }
                HStack {
                    Text("月额度剩余低于")
                    Spacer()
                    TextField("", value: Binding(get: { st.monthlyPct }, set: { st.monthlyPct = $0; apply() }),
                              format: .number)
                        .frame(width: 70).multilineTextAlignment(.trailing)
                    Text("%").foregroundStyle(.secondary)
                }
            }
            Section("余额与月额度") {
                Stepper("每 \(Int(st.interval)) 分钟查一次", value: Binding(get: { st.interval },
                        set: { st.interval = $0; apply() }), in: 5...240, step: 5)
                TextField("放 API key 的文件夹", text: Binding(get: { st.secretsDir }, set: { st.secretsDir = $0 }))
                    .onSubmit { apply() }
                Text("文件夹里一个服务一个 .env 文件。key 只在查询时读进内存，不会写进小组件的数据文件。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("立即刷新") { st.save(); model.runFetcher(force: true) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// ───────── 应用 ─────────

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!                       // 桌面小组件
    var host: NSHostingView<WidgetView>!
    var island: IslandPanel!
    var islandHost: NSHostingView<IslandView>!
    let islandState = IslandState()
    var islandScreenID: UInt32?
    var islandHiddenForFullscreen = false
    var trackingArea: NSTrackingArea?
    var statusItem: NSStatusItem!
    let popover = NSPopover()
    var subs = Set<AnyCancellable>()
    var dragMonitor: Any?
    var islandTimer: Timer?
    var dragging = false
    let model = WidgetModel()
    var settingsWindow: NSWindow?

    func openSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 520),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Agent 额度小组件 设置"
            w.isReleasedWhenClosed = false
            settingsWindow = w
        }
        // 每次打开重新读一遍设置文件
        let h = NSHostingView(rootView: SettingsView(model: model))
        settingsWindow?.contentView = h
        settingsWindow?.setContentSize(h.fittingSize)
        settingsWindow?.center()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    // ── 桌面小组件 ──

    // 圆环数量变了（比如刚登录 Codex）就重新算窗口大小，右上角位置不动
    func fitWindow() {
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        var f = window.frame
        guard abs(f.width - size.width) > 0.5 || abs(f.height - size.height) > 0.5 else { return }
        f.origin.x = f.maxX - size.width
        f.origin.y = f.maxY - size.height
        f.size = size
        window.setFrame(f, display: true)
    }

    func savePrefs() {
        var p = Prefs()
        p.mode = model.mode
        p.x = Double(window.frame.minX)
        p.y = Double(window.frame.maxY)
        p.screen = islandScreenID
        p.save()
    }

    // 把桌面小组件放回某块屏幕的可见范围内
    func clampDesk(_ f: NSRect) -> NSRect {
        let center = NSPoint(x: f.midX, y: f.midY)
        let s = NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) }
            ?? NSScreen.screens.max { $0.frame.intersection(f).width * $0.frame.intersection(f).height
                                      < $1.frame.intersection(f).width * $1.frame.intersection(f).height }
            ?? NSScreen.main
        guard let v = s?.visibleFrame else { return f }
        var r = f
        r.origin.x = min(max(r.minX, v.minX), v.maxX - r.width)
        r.origin.y = min(max(r.minY, v.minY), v.maxY - r.height)
        return r
    }

    // ── 灵动岛 ──

    func islandScreen() -> NSScreen? {
        NSScreen.screens.first { displayID($0) == islandScreenID } ?? NSScreen.main ?? NSScreen.screens.first
    }

    func measureRow() -> CGSize {
        let h = NSHostingView(rootView: PanelView(model: model))
        return h.fittingSize
    }

    // 收起时：整排宽度，以及有刘海时左右两块里较宽那块的宽度
    func measureMini() -> (CGFloat, CGFloat) {
        let ai = model.islandTiles
        guard !ai.isEmpty else { return (0, 62) }
        func w(_ t: [Tile]) -> CGFloat { t.isEmpty ? 0 : NSHostingView(rootView: MiniRow(tiles: t)).fittingSize.width }
        let half = (ai.count + 1) / 2
        let side = max(w(Array(ai.prefix(half))), w(Array(ai.dropFirst(half)))) + 20
        return (w(ai), max(62, side))
    }

    func islandRect(expanded: Bool) -> NSRect? {
        guard let s = islandScreen() else { return nil }
        let g = topGeo(s)
        let size = expanded ? islandState.expandedSize : islandState.collapsedSize
        return NSRect(x: (g.centerX - size.width / 2).rounded(), y: g.top - size.height,
                      width: size.width.rounded(), height: size.height)
    }

    // 窗口只有胶囊 / 展开面板那么大，空白处不会挡住菜单栏和下面的窗口
    func layoutIsland() {
        guard let s = islandScreen() else { return }
        let g = topGeo(s)
        islandState.notchWidth = g.notchWidth
        islandState.barHeight = g.barHeight
        islandState.rowSize = measureRow()
        (islandState.miniWidth, islandState.sideWidth) = measureMini()
        if let r = islandRect(expanded: islandState.expanded) { island.setFrame(r, display: true) }
        // 收起余额抽屉后，鼠标可能已经在新面板之外。
        if islandState.expanded { updateIslandHover() }
    }

    func updateIslandHover() {
        guard model.mode == .island, island.isVisible, !islandHiddenForFullscreen, !dragging,
              let current = islandRect(expanded: islandState.expanded) else { return }
        // 只按当前形状判定，收起时同步缩小窗口，避免旧面板继续接收鼠标。
        let inside = islandState.contains(NSEvent.mouseLocation, in: current)
        guard inside != islandState.expanded, let target = islandRect(expanded: inside) else { return }
        islandState.expanded = inside
        island.setFrame(target, display: true)
    }

    func installTracking() {
        if let t = trackingArea { islandHost.removeTrackingArea(t) }
        // 从圆角的透明部分滑进或滑出时，鼠标仍在矩形窗口内。
        island.acceptsMouseMovedEvents = true
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        islandHost.addTrackingArea(t)
        trackingArea = t
    }
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) { updateIslandHover() }
    @objc(mouseMoved:) func mouseMoved(with event: NSEvent) { updateIslandHover() }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { updateIslandHover() }

    // 当前屏幕上有全屏应用（窗口盖住整块屏幕，菜单栏也藏起来了）
    func screenHasFullscreenApp(_ s: NSScreen) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]],
              let primaryH = NSScreen.screens.first?.frame.height else { return false }
        let f = s.frame
        let cg = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)  // 换成左上为原点
        let me = ProcessInfo.processInfo.processIdentifier
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  (w[kCGWindowOwnerPID as String] as? Int32) != me,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            if abs(r.minX - cg.minX) < 1, abs(r.minY - cg.minY) < 1,
               abs(r.width - cg.width) < 1, abs(r.height - cg.height) < 1 { return true }
        }
        return false
    }

    // 灵动岛模式下定时检查：全屏时隐藏；鼠标进出兜底（个别情况下系统不发进出事件）
    func islandTick() {
        guard model.mode == .island, let s = islandScreen() else { return }
        let full = screenHasFullscreenApp(s)
        if full != islandHiddenForFullscreen {
            islandHiddenForFullscreen = full
            if full {
                island.orderOut(nil)
                islandState.expanded = false
            } else {
                layoutIsland()
                island.orderFrontRegardless()
            }
        }
        updateIslandHover()
    }

    func showIsland() {
        islandHiddenForFullscreen = false
        islandState.expanded = false
        layoutIsland()
        island.alphaValue = 0
        island.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; island.animator().alphaValue = 1 }
        islandTimer?.invalidate()
        islandTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.islandTick() }
        islandTick()
    }

    func hideIsland() {
        islandTimer?.invalidate(); islandTimer = nil
        island.orderOut(nil)
        islandState.expanded = false
    }

    // 桌面小组件吸进灵动岛
    // restore：之后回到桌面模式时小组件放在哪（拖上来吸附时用拖动前的位置）
    func enterIsland(on s: NSScreen, animated: Bool, restore: NSRect? = nil) {
        let deskFrame = restore ?? window.frame
        islandScreenID = displayID(s)
        model.mode = .island
        if animated && window.isVisible {
            let g = topGeo(s)
            let small = NSRect(x: g.centerX - 60, y: g.top - g.barHeight, width: 120, height: g.barHeight)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                window.animator().setFrame(small, display: true)
                window.animator().alphaValue = 0
            }, completionHandler: {
                self.window.orderOut(nil)
                self.window.setFrame(deskFrame, display: false)
                self.window.alphaValue = 1
                if self.model.mode == .island { self.showIsland() }
            })
        } else {
            window.orderOut(nil)
            window.setFrame(deskFrame, display: false)
            showIsland()
        }
        var p = Prefs()
        p.mode = .island
        p.x = Double(deskFrame.minX); p.y = Double(deskFrame.maxY)
        p.screen = islandScreenID
        p.save()
    }

    func setMode(_ m: Mode) {
        popover.performClose(nil)
        switch m {
        case .island:
            guard model.mode != .island else { return }
            let s = window.isVisible ? (window.screen ?? NSScreen.main) : (islandScreen() ?? NSScreen.main)
            if let s { enterIsland(on: s, animated: window.isVisible) }
            return
        case .desktop:
            hideIsland()
            window.setFrame(clampDesk(window.frame), display: false)
            window.alphaValue = 1
            window.orderFront(nil)
        case .menubar:
            hideIsland()
            window.orderOut(nil)
        }
        model.mode = m
        savePrefs()
    }

    // ── 拖动 ──

    // 按下的位置落在某个可点区域里，就直接执行它（SwiftUI 的宿主视图不一定把命中交给子视图，所以自己算坐标）
    func clickZone(at e: NSEvent) -> ClickZoneView? {
        guard let cv = e.window?.contentView else { return nil }
        func walk(_ v: NSView) -> ClickZoneView? {
            if let z = v as? ClickZoneView, !z.isHiddenOrHasHiddenAncestor,
               z.convert(z.bounds, to: nil).contains(e.locationInWindow) { return z }
            for s in v.subviews.reversed() { if let z = walk(s) { return z } }
            return nil
        }
        return walk(cv)
    }

    func whenMouseUp(_ f: @escaping () -> Void) {
        if NSEvent.pressedMouseButtons & 1 == 0 { f(); return }
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
            if NSEvent.pressedMouseButtons & 1 == 0 { t.invalidate(); f() }
        }
    }

    // 松手时离某块屏幕的顶部正中够近，就吸成灵动岛
    func snapScreen(for f: NSRect) -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? window.screen
        else { return nil }
        let g = topGeo(s)
        let dx = abs(f.midX - g.centerX)
        let dy = s.visibleFrame.maxY - f.maxY          // 小组件顶边到菜单栏下沿的距离
        return (dx <= 100 && dy <= 80) ? s : nil
    }

    func dragDesk(_ e: NSEvent) {
        let start = window.frame
        window.performDrag(with: e)
        whenMouseUp { [weak self] in
            guard let self else { return }
            let f = self.window.frame
            guard hypot(f.minX - start.minX, f.minY - start.minY) > 2 else { return }   // 只是点了一下
            if let s = self.snapScreen(for: f) {
                self.enterIsland(on: s, animated: true, restore: start)
            } else {
                self.savePrefs()
            }
        }
    }

    func dragIsland(_ e: NSEvent) {
        guard let home = islandRect(expanded: islandState.expanded) else { return }
        dragging = true
        island.performDrag(with: e)
        whenMouseUp { [weak self] in
            guard let self else { return }
            self.dragging = false
            let f = self.island.frame
            if home.maxY - f.maxY > 50 {
                // 往下拖出来了：在松手的地方变回桌面小组件（顶边中点对齐）
                self.hideIsland()
                var d = self.window.frame
                d.origin.x = f.midX - d.width / 2
                d.origin.y = f.maxY - d.height
                self.window.setFrame(self.clampDesk(d), display: false)
                self.window.alphaValue = 1
                self.window.orderFront(nil)
                self.model.mode = .desktop
                self.savePrefs()
            } else if !self.islandState.contains(NSEvent.mouseLocation, in: home) {
                self.islandState.expanded = false
                self.layoutIsland()
            } else if f.origin != home.origin {
                // 没拖够：弹回去
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.island.animator().setFrame(home, display: true)
                }
            }
        }
    }

    // ── 菜单栏图标 ──

    func updateStatus() {
        guard let b = statusItem.button else { return }
        let r = model.primary
        let img = NSImage(systemSymbolName: r?.symbol ?? "circle.dashed", accessibilityDescription: "Agent 额度")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
        img?.isTemplate = true
        b.image = img
        b.imagePosition = .imageLeading
        let t = r?.pct.map { " \(Int($0.rounded()))%" } ?? " —"
        b.attributedTitle = NSAttributedString(string: t, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
        b.toolTip = r.map { "\($0.label) 剩余" + ($0.sub.isEmpty ? "" : $0.sub.hasSuffix("后") ? "，\($0.sub)重置" : "，\($0.sub)") }
    }

    func statusMenu() -> NSMenu {
        let m = NSMenu()
        func item(_ title: String, _ sel: Selector, _ on: Bool = false) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            m.addItem(i)
        }
        item("显示桌面小组件", #selector(menuDesktop), model.mode == .desktop)
        item("灵动岛模式", #selector(menuIsland), model.mode == .island)
        item("只用菜单栏（隐藏桌面小组件）", #selector(menuBarOnly), model.mode == .menubar)
        m.addItem(.separator())
        item("立即刷新", #selector(menuRefresh))
        item("设置…", #selector(menuSettings))
        item("退出小组件", #selector(menuQuit))
        return m
    }
    @objc func menuDesktop() { setMode(.desktop) }
    @objc func menuIsland() { setMode(.island) }
    @objc func menuBarOnly() { setMode(.menubar) }
    @objc func menuRefresh() { model.runFetcher(force: true) }
    @objc func menuQuit() { NSApp.terminate(nil) }
    @objc func menuSettings() { openSettings() }

    @objc func statusClicked(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            statusItem.menu = statusMenu()
            sender.performClick(nil)       // 弹出菜单
            statusItem.menu = nil          // 还原，下次左键仍然是弹窗
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        if let v = popover.contentViewController?.view { popover.contentSize = v.fittingSize }
        NSApp.activate(ignoringOtherApps: true)   // 不激活的话点别处弹窗不会自动关
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    // ── 启动 ──

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 桌面小组件
        host = NSHostingView(rootView: WidgetView(model: model))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        // 贴在桌面层：比桌面图标高一层（不然会被访达的桌面图标盖住，点不到也拖不动），但仍在所有普通窗口之下
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isMovableByWindowBackground = true

        // 灵动岛：比菜单栏高，所有桌面空间都显示；不加 .fullScreenAuxiliary，全屏应用的空间里不出现
        islandHost = NSHostingView(rootView: IslandView(model: model, st: islandState))
        island = IslandPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 32),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        island.contentView = islandHost
        island.isOpaque = false
        island.backgroundColor = .clear
        island.hasShadow = false
        island.isFloatingPanel = true     // 要在设置层级之前，不然会把层级改回“浮动”
        island.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        island.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        island.hidesOnDeactivate = false
        island.becomesKeyOnlyIfNeeded = true
        installTracking()

        // 菜单栏图标
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "AgentWidgetStatus"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusClicked(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient
        popover.animates = true
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.contentViewController = NSHostingController(rootView: PopoverView(model: model))
        updateStatus()

        // 恢复上次的模式和位置（没有记录就沿用旧版本系统记住的位置，再没有就放右上角）
        let prefs = Prefs.load()
        islandScreenID = prefs?.screen
        if let p = prefs, let x = p.x, let y = p.y {
            window.setFrameTopLeftPoint(NSPoint(x: x, y: y))
        } else if !window.setFrameUsingName("AgentWidget"), let s = NSScreen.main?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: s.maxX - size.width - 24, y: s.maxY - size.height - 24))
        }
        fitWindow()   // 记住的位置可能来自旧版本（圆环数量不同）
        window.setFrame(clampDesk(window.frame), display: false)   // 屏幕可能拔掉了
        switch prefs?.mode ?? .desktop {
        case .desktop: model.mode = .desktop; window.orderFront(nil)
        case .island: enterIsland(on: islandScreen() ?? NSScreen.main!, animated: false)
        case .menubar: model.mode = .menubar
        }

        // 拖动：在小组件上按下左键，就让窗口跟着鼠标走。
        // 不依赖系统的“按住窗口背景就能拖”——界面是 SwiftUI 画的，在部分 macOS 上按下会被 SwiftUI 接走，系统就不拖了。
        // 这里在事件分发给界面之前就接住，小组件不在前台时的第一下点击也能拖。右键菜单不受影响。
        dragMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            if event.window === self.window || event.window === self.island, let z = self.clickZone(at: event) {
                z.action(); return nil
            }
            if event.window === self.window { self.dragDesk(event); return nil }
            if event.window === self.island { self.dragIsland(event); return nil }
            return event
        }

        model.$tiles.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateStatus()
                self.fitWindow()
                if self.model.mode == .island {
                    let row = self.measureRow()
                    let mini = self.measureMini()
                    if row != self.islandState.rowSize || mini.0 != self.islandState.miniWidth
                        || mini.1 != self.islandState.sideWidth { self.layoutIsland() }
                }
            }
        }.store(in: &subs)

        Publishers.Merge4(model.$drawerOpen.map { _ in () }, model.$balances.map { _ in () }, model.$monthly.map { _ in () },
                          model.$extrasUpdated.map { _ in () })
            .receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.fitWindow()
                    if self.model.mode == .island { self.layoutIsland() }
                    if self.popover.isShown, let v = self.popover.contentViewController?.view {
                        self.popover.contentSize = v.fittingSize
                    }
                }
            }.store(in: &subs)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.model.mode == .island { self.layoutIsland() }
            if self.model.mode == .desktop { self.window.setFrame(self.clampDesk(self.window.frame), display: true) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.islandTick()
        }
    }

    // 只用菜单栏时又双击打开了应用：把桌面小组件找回来（以防菜单栏图标被刘海挡住找不到）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if model.mode == .menubar { setMode(.desktop) }
        return false
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
