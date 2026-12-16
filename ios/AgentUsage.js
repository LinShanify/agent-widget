// Agent 额度小组件（iPhone · Scriptable）
// 数据来源：电脑（Mac 或 Windows）同步到 iCloud 云盘的 agent-usage.json；也可以开启“手机直连”，不靠电脑直接查 Codex / Claude
// 只放四个：Claude、Gemini、AG（Antigravity 里的 Claude / GPT）、Codex；外圈每周，内圈 5 小时
// 用法见 README 的「iPhone 小组件」一节：在 Scriptable 里新建脚本，粘贴本文件全部内容 → 主屏幕添加 Scriptable 小组件 → 选这个脚本

// ===================== 读电脑同步的数据 =====================
// iCloud 文件刚更新时，手机上可能还没下载好，小组件一次读不到很常见。
// 所以多试几次；读到了就在手机本地存一份，读不到就用上次那份，不显示空白。
const VERSION = "2026-12-16e"
const localFM = FileManager.local()
const cachePath = localFM.joinPath(localFM.documentsDirectory(), "agent-usage-cache.json")
const problems = []

function sleep(ms) { return new Promise(r => Timer.schedule(ms, false, r)) }
// 这份数据是什么时候的：旧格式没有 synced，就看各家最后更新时间
function stamp(d) { return (d && (d.synced || Math.max(0, ...["claude", "gemini", "codex"].map(k => (d[k] || {}).updated || 0)))) || 0 }
function hasUsage(d) { return !!d && ["claude", "gemini", "codex"].some(k => Object.keys(d[k] || {}).length) }

async function readSynced(fm, path, name) {
  try {
    // 下载最多等 6 秒：小组件在后台的时间很短，不能一直等
    await Promise.race([fm.downloadFileFromiCloud(path).catch(e => problems.push(name + " 下载：" + e)), sleep(6000)])
  } catch (e) { problems.push(name + " 下载：" + e) }
  try {
    const d = JSON.parse(fm.readString(path))
    if (hasUsage(d)) return d
    problems.push(name + " 内容是空的")
  } catch (e) { problems.push(name + " 读取：" + e) }
  return null
}

let cache = {}
try { if (localFM.fileExists(cachePath)) cache = JSON.parse(localFM.readString(cachePath)) || {} } catch (e) {}

// 先走网络：电脑把数据放在自己的小接口上（仓库的 worker/），小组件在后台也能马上取到，不用等 iCloud 下载。
// 地址和读密钥由电脑放进 agent-usage-setup.json，第一次在 App 里运行时存进这台手机的钥匙串，随后删掉那个文件。
const KEY_URL = "agentwidget.remote.url", KEY_READ = "agentwidget.remote.token"
if (!config.runsInWidget) {
  try {
    const fm = FileManager.iCloud()
    const p = fm.joinPath(fm.documentsDirectory(), "agent-usage-setup.json")
    if (fm.fileExists(p)) {
      await Promise.race([fm.downloadFileFromiCloud(p), sleep(10000)])
      const c = JSON.parse(fm.readString(p))
      if (c && c.url && c.token) {
        Keychain.set(KEY_URL, c.url)
        Keychain.set(KEY_READ, c.token)
        fm.remove(p)
      }
    }
  } catch (e) { problems.push("保存接口密钥：" + e) }
}
async function readRemote() {
  if (!Keychain.contains(KEY_URL) || !Keychain.contains(KEY_READ)) { problems.push("还没有接口密钥"); return null }
  try {
    const r = new Request(Keychain.get(KEY_URL))
    r.timeoutInterval = 8
    r.headers = { Authorization: "Bearer " + Keychain.get(KEY_READ) }
    const text = await r.loadString()
    const code = r.response ? r.response.statusCode : 0
    if (code !== 200) { problems.push("接口返回 " + code); return null }
    const d = JSON.parse(text)
    if (hasUsage(d)) return d
    problems.push("接口里没有数据")
  } catch (e) { problems.push("接口：" + e) }
  return null
}

// 网络取不到、或取到的太旧，再读 iCloud。agent-usage-mac.json 只有电脑写，手机只读；agent-usage.json 是 Windows 版和旧版用的名字
const places = []
try {
  const fm = FileManager.iCloud()
  for (const n of ["agent-usage-mac.json", "agent-usage.json"]) {
    const p = fm.joinPath(fm.documentsDirectory(), n)
    if (n === "agent-usage-mac.json" || fm.fileExists(p)) places.push([fm, p, n])
  }
} catch (e) { problems.push("iCloud：" + e) }
try {   // 手动加过文件书签 AgentWidget（iCloud 云盘/AgentWidget）的，也试一下
  if (localFM.bookmarkExists("AgentWidget")) places.push([localFM, localFM.joinPath(localFM.bookmarkedPath("AgentWidget"), "agent-usage.json"), "书签"])
} catch (e) {}
let data = await readRemote()
let from = data ? "接口" : ""
for (let i = 0; 2 > i && (!data || Date.now() / 1000 - stamp(data) > 1800); i++) {
  if (i) await sleep(1000)
  const got = [data, ...(await Promise.all(places.map(p => readSynced(p[0], p[1], p[2]))))].filter(Boolean)
  const best = got.sort((x, y) => stamp(y) - stamp(x))[0] || null   // 几份都读到，用最新的
  if (best !== data) from = "iCloud"
  data = best
}
const fresh = !!data
if (!data || stamp(cache.data) > stamp(data)) { data = cache.data || data || {}; from = "上次存的" }
const ageMin = stamp(data) ? (Date.now() / 1000 - stamp(data)) / 60 : 0
// App 里和小组件里各算各的第一次，两边换新版后都会留一条记录
const seen = cache.version === VERSION ? cache.seen || {} : {}
const where = config.runsInWidget ? "widget" : "app"
const firstRun = seen[where] !== from
seen[where] = from
try { localFM.writeString(cachePath, JSON.stringify({ version: VERSION, seen, data })) } catch (e) { problems.push("本地缓存：" + e) }
// 换了新版本、数据来源变了、在 App 里运行、没读到、或读到的太旧时，留一条记录，电脑上能看到原因
if (firstRun || !config.runsInWidget || !fresh || ageMin > 40) {
  try {
    const fm = FileManager.iCloud()
    fm.writeString(fm.joinPath(fm.documentsDirectory(), "agent-usage-phone-log.json"), JSON.stringify({
      version: VERSION, ran: new Date().toString(), widget: config.runsInWidget, family: config.widgetFamily || "",
      from, fresh, hasData: hasUsage(data), data: stamp(data), ageMin: Math.round(ageMin), claudeUsed: ((data.claude || {}).seven_day || {}).used_percentage, problems }))
  } catch (e) {}
}

// ===================== 手机直连（不靠电脑） =====================
// Codex ：在 App 里登录一次 ChatGPT，网页的访问令牌会存进这台手机的钥匙串（只在本机，不发到别处），
//         小组件在后台用它直接查额度。令牌大约 10 天过期，过期后打开 Scriptable 运行一次本脚本就会续上。
// Claude：claude.ai 的登录凭证网页脚本读不到，所以只在 App 里运行本脚本时，通过已登录的网页查一次，存下来给小组件用。
// Gemini：数据在电脑上开着的 Antigravity 里，手机拿不到，只能靠电脑同步。
// 电脑同步的数据和手机自己查到的数据，哪份更新就用哪份。
const KEY_TOKEN = "agentwidget.codex.token"
const KEY_ACCOUNT = "agentwidget.codex.account"
const KEY_CLAUDE_ON = "agentwidget.claude.on"
const phoneFM = FileManager.iCloud()
const phonePath = phoneFM.joinPath(phoneFM.documentsDirectory(), "agent-usage-phone.json")

function loadPhone() {
  try {
    if (phoneFM.fileExists(phonePath)) return JSON.parse(phoneFM.readString(phonePath)) || {}
  } catch (e) {}
  return {}
}
function savePhone(p) {
  if (!Object.keys(p).length && !phoneFM.fileExists(phonePath)) return   // 没开手机直连就不留空文件
  try { phoneFM.writeString(phonePath, JSON.stringify(p)) } catch (e) {}
}

// 读 JWT 里的过期时间（只看有效期，不显示令牌本身）
function tokenExpiry(token) {
  try {
    let b = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/")
    while (b.length % 4) b += "="
    const p = JSON.parse(Data.fromBase64String(b).toRawString())
    return p.exp || null
  } catch (e) { return null }
}

// Codex 返回 → 和电脑版一样的格式：按窗口长度归类，一天以内算 5 小时，更长的算每周
function codexWindows(d) {
  const out = {}
  const rl = (d && d.rate_limit) || {}
  for (const k of ["primary_window", "secondary_window"]) {
    const w = rl[k]
    if (!w || num(w.used_percent) == null) continue
    const secs = num(w.limit_window_seconds) || 0
    let reset = num(w.reset_at)
    if (reset == null && num(w.reset_after_seconds) != null) reset = Date.now() / 1000 + num(w.reset_after_seconds)
    if (reset != null && reset > 1e12) reset = reset / 1000
    out[secs && 86400 >= secs ? "five_hour" : "weekly"] = { used_percentage: num(w.used_percent), resets_at: reset }
  }
  return out
}

// Claude 返回 → 和电脑版一样的格式
function claudeWindows(d) {
  const out = {}
  for (const k of ["five_hour", "seven_day"]) {
    const w = d && d[k]
    if (!w || num(w.utilization) == null) continue
    const t = w.resets_at ? Date.parse(w.resets_at) : NaN
    out[k] = { used_percentage: num(w.utilization), resets_at: isNaN(t) ? null : t / 1000 }
  }
  return out
}

// 在已登录的网页里执行的查询代码：结果写进 window.__agentResult，脚本每半秒读一次
const CLAUDE_JS = `
(function () {
  window.__agentResult = null
  const done = function (s) { window.__agentResult = s }
  ;(async function () {
    try {
      const r = await fetch('/api/organizations', { credentials: 'include' })
      if (r.status !== 200) { done(JSON.stringify({ err: '没有登录 Claude（' + r.status + '）' })); return }
      const orgs = await r.json()
      for (const o of orgs) {
        const u = await fetch('/api/organizations/' + o.uuid + '/usage', { credentials: 'include' })
        if (u.status === 200) { done(JSON.stringify({ ok: true, usage: await u.json() })); return }
      }
      done(JSON.stringify({ err: '没有找到额度（需要 Pro / Max 订阅）' }))
    } catch (e) { done(JSON.stringify({ err: String(e) })) }
  })()
  return 'started'
})()
`

const CODEX_JS = `
(function () {
  window.__agentResult = null
  const done = function (s) { window.__agentResult = s }
  ;(async function () {
    try {
      const s = await fetch('/api/auth/session', { credentials: 'include' })
      const sj = await s.json()
      if (!sj || !sj.accessToken) { done(JSON.stringify({ err: '没有登录 ChatGPT' })); return }
      const h = { Authorization: 'Bearer ' + sj.accessToken, Accept: 'application/json' }
      if (sj.account && sj.account.id) h['ChatGPT-Account-Id'] = sj.account.id
      const u = await fetch('/backend-api/wham/usage', { headers: h, credentials: 'include' })
      if (u.status !== 200) { done(JSON.stringify({ err: '额度接口 ' + u.status })); return }
      const d = await u.json()
      done(JSON.stringify({ ok: true, plan: d.plan_type, rate_limit: d.rate_limit, token: sj.accessToken, account: (sj.account && sj.account.id) || '' }))
    } catch (e) { done(JSON.stringify({ err: String(e) })) }
  })()
  return 'started'
})()
`

async function webQuery(url, js) {
  const wv = new WebView()
  try {
    await wv.loadURL(url)
    await wv.evaluateJavaScript(js, false)
    for (let i = 0; 30 > i; i++) {   // 最多等 15 秒
      await new Promise(function (r) { Timer.schedule(500, false, r) })
      const out = await wv.evaluateJavaScript("window.__agentResult || ''", false)
      if (out) return JSON.parse(out)
    }
    return { err: "等了 15 秒没有结果" }
  } catch (e) {
    return { err: "网页打不开：" + e }
  }
}

// 不开网页，用钥匙串里的令牌直接查 Codex（小组件在后台用这个）
async function codexDirect() {
  if (!Keychain.contains(KEY_TOKEN)) return null
  const token = Keychain.get(KEY_TOKEN)
  const exp = tokenExpiry(token)
  if (exp && Date.now() / 1000 > exp) return { expired: true }
  const r = new Request("https://chatgpt.com/backend-api/wham/usage")
  r.timeoutInterval = 10
  r.headers = { Authorization: "Bearer " + token, Accept: "application/json", "User-Agent": "codex-cli" }
  const acc = Keychain.contains(KEY_ACCOUNT) ? Keychain.get(KEY_ACCOUNT) : ""
  if (acc) r.headers["ChatGPT-Account-Id"] = acc
  try {
    const d = await r.loadJSON()
    const code = r.response ? r.response.statusCode : 0
    if (code === 401) return { expired: true }
    if (code !== 200) return { err: "直连 " + code }
    const w = codexWindows(d)
    return Object.keys(w).length ? { ok: true, plan: d.plan_type, windows: w } : { err: "返回里没有额度" }
  } catch (e) { return { err: String(e) } }
}

async function refreshCodexWeb(phone) {
  const x = await webQuery("https://chatgpt.com/", CODEX_JS)
  if (x && x.token) {
    Keychain.set(KEY_TOKEN, x.token)
    Keychain.set(KEY_ACCOUNT, x.account || "")
    delete x.token
  }
  if (x && x.ok) {
    const w = codexWindows(x)
    if (Object.keys(w).length) phone.codex = Object.assign({ updated: Date.now() / 1000, source: "phone", plan: x.plan }, w)
  }
  return x
}

async function refreshClaudeWeb(phone) {
  const c = await webQuery("https://claude.ai/", CLAUDE_JS)
  if (c && c.ok) {
    const w = claudeWindows(c.usage)
    if (Object.keys(w).length) phone.claude = Object.assign({ updated: Date.now() / 1000, source: "phone" }, w)
  }
  return c
}

async function showLogin(url) {
  const wv = new WebView()
  await wv.loadURL(url)
  await wv.present(true)   // 全屏打开，登录完点左上角关掉
}

async function tell(title, msg) {
  const a = new Alert()
  a.title = title
  a.message = msg
  a.addAction("好")
  await a.present()
}

let phone = loadPhone()
let phoneNotice = ""
if (config.runsInWidget) {
  // 小组件在后台：只能用令牌直连 Codex（Claude 的网页登录在小组件里拿不到）
  const r = await codexDirect()
  if (r && r.ok) {
    phone.codex = Object.assign({ updated: Date.now() / 1000, source: "phone", plan: r.plan }, r.windows)
    savePhone(phone)
  } else if (r && r.expired) {
    phoneNotice = "Codex 登录过期了：打开 Scriptable 运行一次 AgentUsage 就会续上"
  }
} else {
  // 在 App 里运行：先选要做什么
  const codexOn = Keychain.contains(KEY_TOKEN)
  const claudeOn = Keychain.contains(KEY_CLAUDE_ON)
  const a = new Alert()
  a.title = "Agent 额度小组件"
  a.message = "手机直连（不靠电脑）：Codex " + (codexOn ? "已开启" : "未开启") + "，Claude " + (claudeOn ? "已开启" : "未开启")
  a.addAction("刷新并预览")
  a.addAction("开启 Codex 手机直连（登录 ChatGPT）")
  a.addAction("开启 Claude 手机直连（登录 Claude）")
  if (codexOn || claudeOn) a.addDestructiveAction("关闭手机直连")
  a.addCancelAction("只预览")
  const choice = await a.presentSheet()

  if (choice === 1) await showLogin("https://chatgpt.com/auth/login")
  if (choice === 2) await showLogin("https://claude.ai/login")
  if (choice === 3) {
    if (Keychain.contains(KEY_TOKEN)) Keychain.remove(KEY_TOKEN)
    if (Keychain.contains(KEY_ACCOUNT)) Keychain.remove(KEY_ACCOUNT)
    if (Keychain.contains(KEY_CLAUDE_ON)) Keychain.remove(KEY_CLAUDE_ON)
    phone = {}
    savePhone(phone)
    await tell("已关闭手机直连", "已删除本机钥匙串里的 Codex 令牌和手机查到的数据。以后只显示电脑同步的数据。")
  }
  if (choice === 0 || choice === 1 || choice === 2) {
    if (codexOn || choice === 1) {
      const x = await refreshCodexWeb(phone)
      if (choice === 1) {
        if (x && x.ok) {
          const exp = tokenExpiry(Keychain.get(KEY_TOKEN))
          await tell("Codex 手机直连已开启", "小组件会在后台自己刷新 Codex。" + (exp ? "\n登录大约在 " + new Date(exp * 1000).toLocaleString() + " 过期，到时候打开一次 Scriptable 运行 AgentUsage 就会续上。" : ""))
        } else {
          await tell("没有开启成功", ((x && x.err) || "未知原因") + "\n请用邮箱登录 ChatGPT 后再试一次。")
        }
      }
    }
    if (claudeOn || choice === 2) {
      const c = await refreshClaudeWeb(phone)
      if (choice === 2) {
        if (c && c.ok) {
          Keychain.set(KEY_CLAUDE_ON, "1")
          await tell("Claude 手机直连已开启", "Claude 只在打开 Scriptable 运行 AgentUsage 时刷新，小组件显示最近一次的结果。")
        } else {
          await tell("没有开启成功", ((c && c.err) || "未知原因") + "\n请用邮箱登录 Claude 后再试一次。")
        }
      }
    }
    savePhone(phone)
  }
}

// 合并：电脑同步的数据和手机查到的数据，哪份更新用哪份
for (const k of ["claude", "codex"]) {
  const p = phone[k], c = data[k]
  if (p && Object.keys(p).length && (!c || !Object.keys(c).length || (num(p.updated) || 0) > (num(c.updated) || 0))) data[k] = p
}

const CLAY = new Color("#D97757")
const AGCLAY = new Color("#F5B38C")   // Antigravity 里的 Claude / GPT，比 Claude 浅一档
const BLUE = new Color("#4C8DF6")
const SILVER = new Color("#DCE0EA")   // Codex（ChatGPT）用浅银灰
const RED = new Color("#FF453A")
const DIM = new Color("#ffffff", 0.42)
const CODE = "chevron.left.forwardslash.chevron.right"
const now = Date.now() / 1000
const LATE = 1800   // 过了重置时间半小时还没收到新数据，就不猜 100%，显示「—」

function num(v) {
  if (v === null || v === undefined) return null
  const n = Number(v)
  return isNaN(n) ? null : n
}

function countdown(t) {
  if (t == null) return ""
  const s = Math.floor(t - now)
  if (0 >= s) return "已重置"
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60)
  if (h >= 24) return `${Math.floor(h / 24)}天${h % 24}时`
  if (h > 0) return `${h}时${m}分`
  return `${m}分`
}

// Claude / Codex：used_percentage + resets_at。没有这个窗口返回 null（不画）
function usedWindow(w) {
  if (!w || num(w.used_percentage) == null) return null
  const reset = num(w.resets_at)
  if (reset != null && now - reset > LATE) return { pct: null, reset: null, lost: true }
  return { pct: reset != null && now > reset ? 100 : Math.max(0, 100 - num(w.used_percentage)), reset }
}

// Antigravity：同一份数据里有两组额度，3p- 开头的是 Claude / GPT，其余是 Gemini
function agWindow(isThird, match) {
  const g = data.gemini || {}
  const q = g.quota || {}
  const k = Object.keys(q).sort().find(k => {
    const l = k.toLowerCase()
    return /^3p-|claude|anthropic|opus|sonnet/.test(l) === isThird && match.some(m => l.includes(m))
  })
  if (!k) return null
  const b = q[k]
  const frac = num(b.remaining_fraction)
  let reset = num(b.reset_epoch)
  if (reset == null && typeof b.reset_time === "string") {
    const d = Date.parse(b.reset_time)
    if (!isNaN(d)) reset = d / 1000
  }
  if (reset != null && now > reset) reset = null   // 过期的重置时间不显示，比例照用
  return { pct: frac == null ? null : frac * 100, reset }
}

// ===================== 只放这四个 =====================
// five = 内圈（5 小时），week = 外圈（每周）；账号没有的窗口不画
const C = data.claude || {}, X = data.codex || {}, AUTH = data.auth || {}
const AGENTS = {
  claude:   { name: "Claude", color: CLAY,   sym: "asterisk", five: usedWindow(C.five_hour), week: usedWindow(C.seven_day) },
  gemini:   { name: "Gemini", color: BLUE,   sym: "sparkle",  five: agWindow(false, ["5h", "five"]), week: agWindow(false, ["week", "7d"]) },
  agclaude: { name: "AG",     color: AGCLAY, sym: "asterisk", five: agWindow(true, ["5h", "five"]), week: agWindow(true, ["week", "7d"]) },
  codex:    { name: "Codex",  color: SILVER, sym: CODE,       five: usedWindow(X.five_hour), week: usedWindow(X.weekly) },
}
// 想换顺序或少放几个：长按小组件 → 编辑小组件 → Parameter，例如 “codex claude”。不填就是四个全放。
const want = String((typeof args !== "undefined" && args.widgetParameter) || "").toLowerCase()
  .split(/[^a-z]+/).filter(k => AGENTS[k])
const tiles = (want.length ? want : ["claude", "gemini", "agclaude", "codex"]).map(k => {
  const t = AGENTS[k]
  const expired = AUTH[k] === "expired"
  const f = !expired && t.five && t.five.pct != null ? t.five : null
  const w = !expired && t.week && t.week.pct != null ? t.week : null
  const live = [f, w].filter(Boolean)
  // 5 小时额度满着时还没开始倒数：有的不给重置时间，有的一直报「5 小时后」，都写「满额」
  const fiveText = f ? (f.pct >= 100 ? "满额" : countdown(f.reset)) : ""
  const lost = [t.five, t.week].some(x => x && x.lost)
  return {
    name: t.name, color: t.color, sym: t.sym, five: f, week: w, expired,
    low: live.length ? Math.min(...live.map(x => x.pct)) : null,
    text: live.length === 2 ? `${Math.round(f.pct)} · ${Math.round(w.pct)}%` : live.length ? `${Math.round(live[0].pct)}%` : "—",
    label: live.length === 2 ? `${t.name} 5h·周` : live.length ? `${t.name} ${f ? "5h" : "周"}` : t.name,
    sub: expired ? "登录过期"
      : live.length === 2 ? `${fiveText || "—"} · ${countdown(w.reset) || "—"}`
      : live.length ? (f ? fiveText : countdown(w.reset))
      : lost ? "没查到" : "",
  }
})

// Scriptable 没有圆弧 API，用折线拼，两端补圆头
function drawArc(ctx, S, r, lw, pct, color, track) {
  const c = S / 2
  const at = f => new Point(c + r * Math.cos(2 * Math.PI * f - Math.PI / 2), c + r * Math.sin(2 * Math.PI * f - Math.PI / 2))
  const arc = (to, col) => {
    const n = Math.max(2, Math.ceil(to * 160))
    const pts = []
    for (let i = 0; n >= i; i++) pts.push(at(to * i / n))
    const p = new Path()
    p.addLines(pts)
    ctx.addPath(p)
    ctx.setStrokeColor(col)
    ctx.setLineWidth(lw)
    ctx.strokePath()
  }
  arc(1, new Color("#ffffff", track))
  if (pct == null || 0 >= pct) return
  const f = Math.min(1, pct / 100)
  const col = 20 >= pct ? RED : color
  arc(f, col)
  ctx.setFillColor(col)
  for (const p of [at(0), at(f)]) ctx.fillEllipse(new Rect(p.x - lw / 2, p.y - lw / 2, lw, lw))
}

// 两个窗口都有：外圈每周、内圈 5 小时；只有一个就画单环
function ringImage(t, mono) {
  const S = 120
  const ctx = new DrawContext()
  ctx.size = new Size(S, S)
  ctx.opaque = false
  ctx.respectScreenScale = true
  const col = mono ? Color.white() : t.color
  const track = mono ? 0.3 : 0.13
  if (t.five && t.week) {
    drawArc(ctx, S, 53, 12, t.week.pct, col, track)
    drawArc(ctx, S, 36, 11, t.five.pct, mono ? col : lighter(t.color), track)
  } else {
    const one = t.five || t.week
    drawArc(ctx, S, 53, 12, one ? one.pct : null, col, track)
  }
  return ctx.getImage()
}

// 内圈用同色系浅一档，和外圈分开
function lighter(c) {
  const p = i => parseInt(c.hex.replace("#", "").substr(i, 2), 16)
  const h = v => Math.round(v + (255 - v) * 0.45).toString(16).padStart(2, "0")
  return new Color("#" + h(p(0)) + h(p(2)) + h(p(4)))
}

function centered(parent, text, font, color) {
  const s = parent.addStack()
  s.addSpacer()
  const t = s.addText(text || " ")
  t.font = font
  t.textColor = color
  t.lineLimit = 1
  t.minimumScaleFactor = 0.6
  s.addSpacer()
}

function ring(parent, t, size, mono) {
  const box = parent.addStack()
  box.addSpacer()
  const r = box.addStack()
  r.size = new Size(size, size)
  r.backgroundImage = ringImage(t, mono)
  r.centerAlignContent()
  if (mono) {
    const n = r.addText(t.expired ? "!" : t.low == null ? "—" : String(Math.round(t.low)))
    n.font = Font.boldRoundedSystemFont(Math.round(size * 0.28))
    n.textColor = Color.white()
    n.lineLimit = 1
    n.minimumScaleFactor = 0.6
  } else {
    const sf = SFSymbol.named(t.sym) || SFSymbol.named("circle")
    sf.applySemiboldWeight()
    const im = r.addImage(sf.image)
    const k = Math.round(size * (t.five && t.week ? 0.24 : 0.34))
    im.imageSize = new Size(k, k)
    im.tintColor = Color.white()
  }
  box.addSpacer()
}

function homeWidget(fam) {
  const w = new ListWidget()
  w.backgroundColor = new Color("#1C1C1E")
  w.refreshAfterDate = new Date(Date.now() + 10 * 60 * 1000)
  const small = fam === "small"
  w.setPadding(10, small ? 8 : 10, 10, small ? 8 : 10)

  const line = list => {
    const row = w.addStack()
    row.layoutHorizontally()
    row.topAlignContent()
    list.forEach((t, i) => {
      if (i > 0) row.addSpacer(2)
      const col = row.addStack()
      col.layoutVertically()
      if (small) {
        ring(col, t, 42)
        col.addSpacer(3)
        centered(col, t.expired ? "过期" : t.text, Font.semiboldRoundedSystemFont(12),
          t.expired || (t.low != null && 20 >= t.low) ? RED : Color.white())
      } else {
        ring(col, t, 58)
        col.addSpacer(6)
        centered(col, t.text, Font.semiboldRoundedSystemFont(15), Color.white())
        col.addSpacer(1)
        centered(col, t.label, Font.mediumSystemFont(10), new Color("#ffffff", 0.62))
        col.addSpacer(1)
        centered(col, t.sub, t.expired ? Font.semiboldSystemFont(9) : Font.systemFont(9), t.expired ? RED : DIM)
      }
    })
  }
  w.addSpacer()
  if (small) {
    line(tiles.slice(0, 2))
    if (tiles.length > 2) { w.addSpacer(8); line(tiles.slice(2, 4)) }
  } else {
    line(tiles)
  }
  // 平时没有底部文字；只在还没数据或手机直连过期时提示一行
  const hasData = ["claude", "gemini", "codex"].some(k => Object.keys(data[k] || {}).length)
  const stale = ageMin > 60 ? "数据停在 " + (ageMin > 1440 ? Math.floor(ageMin / 1440) + " 天前" : Math.floor(ageMin / 60) + " 小时前") : ""
  const tip = phoneNotice || (hasData ? stale : "还没有数据：打开一次 Scriptable，或检查电脑")
  if (tip && !small) { w.addSpacer(4); centered(w, tip, Font.mediumSystemFont(9), phoneNotice ? RED : DIM) }
  w.addSpacer()
  return w
}

// ===== 锁屏（黑白，空间小）：长方形放四个，圆形放第一个，日期那一行写数字 =====
function lockWidget(fam) {
  const w = new ListWidget()
  w.refreshAfterDate = new Date(Date.now() + 10 * 60 * 1000)
  if (fam === "accessoryInline") {
    w.addText(tiles.map(t => `${t.name} ${t.expired ? "过期" : t.low == null ? "—" : Math.round(t.low)}`).join(" · "))
  } else if (fam === "accessoryCircular") {
    try { w.addAccessoryWidgetBackground = true } catch (e) {}
    ring(w, tiles[0], 56, true)
  } else {
    const row = w.addStack()
    row.layoutHorizontally()
    tiles.slice(0, 4).forEach(t => {
      const col = row.addStack()
      col.layoutVertically()
      ring(col, t, 36, true)
      col.addSpacer(2)
      centered(col, t.name, Font.semiboldRoundedSystemFont(10), Color.white())
    })
  }
  return w
}

const fam = config.widgetFamily || ""
if (config.runsInWidget) {
  Script.setWidget(fam.indexOf("accessory") === 0 ? lockWidget(fam) : homeWidget(fam))
} else {
  await homeWidget("medium").presentMedium()
}
Script.complete()
