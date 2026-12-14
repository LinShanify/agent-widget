"""API 余额与月额度：按量付费的服务查余额，按月给次数的服务查本月还剩多少。

只有在 ~/.agent-widget/config.json 里写了 "secrets_dir"（放 API key 的文件夹）才会查。
那个文件夹里一个服务一个 <名字>.env 文件，每行 变量名=值。
key 只在查询时读进内存，发给该服务自己的接口；结果文件 balances.json 只存数字，不存 key。
"""
import datetime, json, os, re, time, urllib.parse, urllib.request

from common import load, save

DEFAULT_INTERVAL_MIN = 30


def _env(folder, fname):
    out = {}
    try:
        with open(os.path.join(folder, fname)) as f:
            for line in f:
                m = re.match(r"^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$", line)
                if m:
                    out[m[1]] = m[2].strip('"').strip("'")
    except OSError:
        pass
    return out


def _get(url, headers=None, timeout=12):
    h = {"User-Agent": "agent-widget", "Accept": "application/json"}
    h.update(headers or {})
    req = urllib.request.Request(url, headers=h)
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def _day_epoch(s):
    """'2026-12-25' 或 ISO 时间 → 秒。"""
    if not s:
        return None
    try:
        if re.fullmatch(r"\d{4}-\d{2}-\d{2}", s):
            return datetime.datetime.strptime(s, "%Y-%m-%d").timestamp()
        return datetime.datetime.fromisoformat(s.replace("Z", "+00:00")).timestamp()
    except Exception:
        return None


# ---------------- 按量付费：余额 ----------------

def deepseek(folder):
    k = _env(folder, "deepseek.env").get("DEEPSEEK_API_KEY")
    if not k:
        return None
    d = _get("https://api.deepseek.com/user/balance", {"Authorization": f"Bearer {k}"})
    infos = d.get("balance_infos") or []
    pick = next((i for i in infos if float(i.get("total_balance") or 0) > 0), infos[0] if infos else None)
    if not pick:
        return None
    sym = {"CNY": "¥", "USD": "$"}.get(pick.get("currency"), "")
    return {"id": "deepseek", "name": "DeepSeek", "amount": float(pick["total_balance"]), "currency": sym}


def tikhub(folder):
    e = _env(folder, "verblica.env")
    k = e.get("TIKHUB_API_KEY")
    if not k:
        return None
    base = (e.get("TIKHUB_BASE_URL") or "https://api.tikhub.io").rstrip("/")
    d = _get(base + "/api/v1/tikhub/user/get_user_info", {"Authorization": f"Bearer {k}"})
    u = d.get("user_data") or {}
    amt = float(u.get("balance") or 0) + float(u.get("free_credit") or 0)
    return {"id": "tikhub", "name": "TikHub", "amount": amt, "currency": "$"}


def justoneapi(folder):
    k = _env(folder, "justoneapi.env").get("JUSTONEAPI_TOKEN")
    if not k:
        return None
    d = (_get("https://api.justoneapi.com/user/get-balance?token=" + urllib.parse.quote(k)).get("data") or {})
    if d.get("availableBalance") is None:
        return None
    sym = {"CNY": "¥", "USD": "$"}.get(d.get("currency"), "")
    return {"id": "justoneapi", "name": "JustOne", "amount": float(d["availableBalance"]), "currency": sym}


def deepinfra(folder):
    k = _env(folder, "deepinfra.env").get("DEEPINFRA_API_KEY")
    if not k:
        return None
    # 需要 key 带 billing:read。可用余额 = -stripe_balance - recent（与控制台「Prepaid credits」一致）
    d = _get("https://api.deepinfra.com/payment/checklist", {"Authorization": f"Bearer {k}"})
    amt = -float(d.get("stripe_balance") or 0) - float(d.get("recent") or 0)
    return {"id": "deepinfra", "name": "DeepInfra", "amount": round(amt, 2), "currency": "$"}


# ---------------- 按量付费：本月已花（不是余额，越高越要注意） ----------------

def neon(folder):
    e = _env(folder, "neon-api.env")
    k, pid = e.get("NEON_API_KEY"), e.get("NEON_PROJECT_ID")
    if not k or not pid:
        return None
    # 只限一个项目的 key 读不了组织级用量接口，项目详情里的 compute_time_seconds 是本计费期的计算用量
    p = (_get(f"https://console.neon.tech/api/v2/projects/{pid}", {"Authorization": f"Bearer {k}"}).get("project") or {})
    secs = p.get("compute_time_seconds")
    if secs is None:
        return None
    price = float(load("config.json").get("neon_cu_price") or 0.106)   # Launch 档每 CU·小时美元价
    return {"id": "neon", "name": "Neon 本月", "amount": round(secs / 3600 * price, 2), "currency": "$",
            "spend": True, "reset_epoch": _day_epoch(p.get("consumption_period_end")),
            "start_epoch": _day_epoch(p.get("consumption_period_start"))}


# ---------------- 按月给次数：本月剩余 ----------------

def tavily(folder):
    k = _env(folder, "tavily.env").get("TAVILY_API_KEY")
    if not k:
        return None
    a = (_get("https://api.tavily.com/usage", {"Authorization": f"Bearer {k}"}).get("account") or {})
    total = a.get("plan_limit")
    if not total:
        return None
    # 接口不返回重置日期
    return {"id": "tavily", "name": "Tavily", "left": total - (a.get("plan_usage") or 0), "total": total,
            "reset_epoch": None}


def firecrawl(folder):
    k = _env(folder, "firecrawl.env").get("FIRECRAWL_API_KEY")
    if not k:
        return None
    d = (_get("https://api.firecrawl.dev/v2/team/credit-usage", {"Authorization": f"Bearer {k}"}).get("data") or {})
    if d.get("planCredits") is None:
        return None
    return {"id": "firecrawl", "name": "Firecrawl", "left": d.get("remainingCredits"), "total": d["planCredits"],
            "reset_epoch": _day_epoch(d.get("billingPeriodEnd")), "start_epoch": _day_epoch(d.get("billingPeriodStart"))}


def serpapi(folder):
    k = _env(folder, "serpapi.env").get("SERPAPI_API_KEY")
    if not k:
        return None
    d = _get("https://serpapi.com/account.json?api_key=" + urllib.parse.quote(k))
    total = d.get("searches_per_month")
    if not total:
        return None
    reset = _day_epoch(d.get("plan_renewal_date"))
    start = None
    if reset:   # 续期日往前推一个自然月
        r = datetime.datetime.fromtimestamp(reset)
        y, m = (r.year, r.month - 1) if r.month > 1 else (r.year - 1, 12)
        start = r.replace(year=y, month=m, day=min(r.day, 28)).timestamp()
    return {"id": "serpapi", "name": "SerpApi", "left": d.get("total_searches_left"), "total": total,
            "reset_epoch": reset, "start_epoch": start}


BALANCES = [deepseek, tikhub, justoneapi, deepinfra, neon]
MONTHLY = [tavily, firecrawl, serpapi]


# ---------------- 历史与推算：还能撑几天 ----------------

HISTORY = "balances_history.json"
DAY = 86400


def _remember(out):
    """每次查完记一笔，保留 31 天。值：余额 / 已花 / 月额度剩余。"""
    pts = load(HISTORY).get("points") or []
    pt = {"t": out["updated"]}
    for x in out["balances"] + out["monthly"]:
        v = x.get("amount", x.get("left"))
        if v is not None:
            pt[x["id"]] = v
    pts = [p for p in pts if p.get("t", 0) >= out["updated"] - 31 * DAY] + [pt]
    save(HISTORY, {"points": pts})
    return pts


def _rate(pts, key, now_v, now_t, falling=True):
    """每天变化多少。只看最近一次充值（或重置）之后、7 天以内的记录，跨度不到 6 小时不算。"""
    ser = [(p["t"], p[key]) for p in pts if p.get(key) is not None]
    start = 0
    for i in range(1, len(ser)):
        jumped = ser[i][1] > ser[i - 1][1] + 1e-9 if falling else ser[i][1] < ser[i - 1][1] - 1e-9
        if jumped:
            start = i
    seg = [x for x in ser[start:] if now_t - x[0] <= 7 * DAY]
    if not seg:
        return None
    t0, v0 = seg[0]
    days = (now_t - t0) / DAY
    if days < 0.25:
        return None
    d = (v0 - now_v) if falling else (now_v - v0)
    return max(0.0, d / days)


def _days(d):
    if d < 1:
        return "不到 1 天"
    return "99+ 天" if d >= 99.5 else f"{round(d)} 天"


def _derive(out, pts, cfg):
    """给每一项加 caption（一句变化说明）、bar（0–1，细条长度）、soon（快用完）、sort（越小越靠前）。"""
    now = out["updated"]
    pct = float((cfg.get("alerts") or {}).get("monthly_pct") or 20)
    for x in out["balances"]:
        cur = x.get("currency", "")
        if x.get("spend"):
            s, e = x.get("start_epoch"), x.get("reset_epoch")
            if s and e and now - s > 0.5 * DAY:
                total_days, gone = (e - s) / DAY, (now - s) / DAY
                proj = x["amount"] / gone * total_days
                x.update(caption=f"月底约 {cur}{proj:.0f}", bar=min(1.0, gone / total_days), proj=round(proj, 2))
            else:
                x.update(caption="本期刚开始", bar=None)
            x.update(soon=False, sort=500)
            continue
        r = _rate(pts, x["id"], x["amount"], now)
        if r is None:
            x.update(caption="攒数据中", bar=None, soon=False, sort=300)
        elif r <= 0:
            x.update(caption="最近没花", bar=1.0, soon=False, sort=400)
        else:
            left_days = x["amount"] / r
            x.update(caption=f"约 {_days(left_days)}用完", rate=f"每天约 {cur}{r:.2f}", bar=min(1.0, left_days / 30),
                     soon=left_days < 7, sort=left_days)
    for x in out["monthly"]:
        left, total = x["left"], x["total"]
        s, e = x.get("start_epoch"), x.get("reset_epoch")
        frac = left / total if total else 0
        x["bar"] = frac
        low = frac * 100 < pct
        if s and e and e > now > s:
            to_reset = (e - now) / DAY
            used_rate = (total - left) / max(0.25, (now - s) / DAY)
            run_out = left / used_rate if used_rate > 0 else None
            if run_out is not None and run_out < to_reset:
                x.update(caption=f"偏快 · {_days(run_out)}用完", soon=True, sort=run_out)
            else:
                x.update(caption=f"{_days(to_reset)}后重置", soon=low, sort=to_reset + 100 if not low else 0)
        else:
            r = _rate(pts, x["id"], left, now)
            if r is None:
                x.update(caption="攒数据中", soon=low, sort=0 if low else 300)
            elif r <= 0:
                x.update(caption="最近没用", soon=low, sort=0 if low else 400)
            else:
                d = left / r
                x.update(caption=f"约 {_days(d)}用完", soon=low or d < 7, sort=d)


def fetch(state, log=lambda *a: None, force=False):
    cfg = load("config.json")
    folder = cfg.get("secrets_dir")
    if not folder:
        return
    folder = os.path.expanduser(folder)
    interval = max(5, int(cfg.get("balance_interval_min") or DEFAULT_INTERVAL_MIN)) * 60
    if not force and time.time() - state.get("balances_last", 0) < interval:
        return
    state["balances_last"] = time.time()
    old = load("balances.json")
    old_by_id = {x.get("id"): x for x in (old.get("balances") or []) + (old.get("monthly") or [])}
    out = {"updated": time.time(), "balances": [], "monthly": []}
    for group, fns in (("balances", BALANCES), ("monthly", MONTHLY)):
        for fn in fns:
            try:
                r = fn(folder)
            except Exception as e:      # 某一家查失败：沿用上次的数，不让它从列表里消失
                log(f"balances: {fn.__name__}", e)
                r = old_by_id.get(fn.__name__)
            if r:
                out[group].append(r)
    try:
        _derive(out, _remember(out), cfg)
    except Exception as e:
        log("balances: derive", e)
    save("balances.json", out)
    log("balances: ok", out)
