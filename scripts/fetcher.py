#!/usr/bin/env python3
"""主动查询额度：桌面小组件每 5 分钟调用一次。
这样你在 Claude 客户端或 Antigravity 编辑器里聊天，圆环也会跟着变。

注意：两个接口都是非官方的（没有公开文档），随时可能失效。
失效时脚本静默退出，小组件继续用状态栏采集到的数据。

  Claude：读取 Claude Code 存在钥匙串里的登录令牌，查询 api.anthropic.com/api/oauth/usage。
          令牌只在内存里用一次，不写盘、不打印。
  Gemini：找到本机正在运行的 Antigravity 语言服务进程，向 127.0.0.1 上的本地端口查询额度。
          Antigravity 没开时，改用官方命令行 agy 的 /usage 查：不开对话，不耗额度。
  Codex ：读取 Codex 的登录信息（~/.codex/auth.json，或钥匙串里的 "Codex Auth"），
          查询 chatgpt.com/backend-api/wham/usage。只读不写，不刷新令牌（刷新会让 Codex 自己的令牌失效）。
"""
import datetime, json, os, re, shutil, socket, subprocess, sys, time, urllib.error, urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import AUTH, DATA_DIR, NAMES, load, login_ok, review_note, save, sync_icloud
import balances

STATE = "fetcher_state.json"
CLAUDE_INTERVAL = 290          # 每 5 分钟查一次；留 10 秒余量，免得定时器早一点点就跳过一轮
GEMINI_INTERVAL = 290
CODEX_INTERVAL = 290
BACKOFF = 600                  # 出错（如 429 / 401）后等 10 分钟再试
DEBUG = bool(os.environ.get("AGENT_WIDGET_DEBUG"))


def log(*a):
    if DEBUG:
        print(*a, file=sys.stderr)


def iso_to_epoch(s):
    if not s or not isinstance(s, str):
        return None
    try:
        s = s.replace("Z", "+00:00")
        if "." in s:   # 截掉过长的小数秒，兼容 Python 3.9 的 fromisoformat
            head, rest = s.split(".", 1)
            frac = re.match(r"\d+", rest).group(0)
            s = head + "." + frac[:6].ljust(6, "0") + rest[len(frac):]
        return datetime.datetime.fromisoformat(s).timestamp()
    except Exception:
        return None


def due(state, key, interval):
    return time.time() >= state.get(key + "_next", 0) and time.time() - state.get(key + "_last", 0) >= interval


# ---------------- 登录过期提醒 ----------------

HOW = {"claude": "在终端运行 claude auth login 重新登录", "codex": "打开一次 Codex，或在终端运行 codex login"}


def online(host):
    try:
        socket.create_connection((host, 443), timeout=5).close()
        return True
    except OSError:
        return False


def notify(title, text):
    """弹一条 Mac 通知，成功返回 True。文字走参数，不拼进脚本。"""
    if sys.platform != "darwin":
        return False
    try:
        r = subprocess.run(["/usr/bin/osascript", "-e", "on run argv", "-e",
                        "display notification (item 2 of argv) with title (item 1 of argv)", "-e", "end run",
                        title, text], capture_output=True, timeout=10)
        return r.returncode == 0
    except Exception as e:
        log("notify:", e)
        return False


def login_failed(name):
    """连续两次失败（隔 10 分钟）才算过期，免得偶发错误误报；过期期间每天提醒一次。"""
    d = load(AUTH)
    now = time.time()
    e = d.setdefault(name, {"since": now, "fails": 0})
    e["fails"] = e.get("fails", 0) + 1
    if e["fails"] >= 2:
        e["expired"] = True
        review_note("expired", NAMES[name], HOW[name])
        if now - e.get("notified", 0) >= 86400 and \
                notify(f"{NAMES[name]} 登录过期", f"额度查不到了。{HOW[name]}。"):
            e["notified"] = now    # 没弹成功就不记，下次再试
    save(AUTH, d)
    log(f"{name}: login failed x{e['fails']}")


# ---------------- Claude ----------------

def claude_login():
    """读 Claude Code 的登录信息，返回 (访问令牌, 到期时间)；没登录返回 (None, None)。
    钥匙串锁着、超时、拒绝访问时抛异常：那是读不到，不是登录过期。"""
    def parse(blob):
        d = json.loads(blob).get("claudeAiOauth") or {}
        exp = d.get("expiresAt")
        return d.get("accessToken") or None, exp / 1000 if isinstance(exp, (int, float)) else None
    if sys.platform == "darwin":
        out = subprocess.run(["security", "find-generic-password", "-s", "Claude Code-credentials", "-w"],
                             capture_output=True, text=True, timeout=10)
        if out.returncode == 0:
            return parse(out.stdout)
        if out.returncode != 44:   # 44 = 钥匙串里没有这一条
            raise RuntimeError(f"security exit {out.returncode}")
    try:   # Linux / 旧版本会存成文件
        with open(os.path.expanduser("~/.claude/.credentials.json")) as f:
            return parse(f.read())
    except FileNotFoundError:
        return None, None


def claude_bin():
    """小组件由 launchd 启动，PATH 里没有 Homebrew，所以要自己找 claude。"""
    path = os.pathsep.join([os.path.expanduser("~/.local/bin"), "/opt/homebrew/bin", "/usr/local/bin",
                            os.environ.get("PATH", "/usr/bin:/bin")])
    return shutil.which("claude", path=path), path


def renew_claude_login():
    """令牌约 8 小时到期，只有命令行版 Claude Code 会续；只用桌面版时没人续，额度就停更。
    这里让官方命令行跑一次 /usage：它是本地命令，不调用模型、不耗额度，顺带把令牌续上。
    续期全由官方程序完成，本脚本不碰刷新令牌。"""
    exe, path = claude_bin()
    if not exe:
        log("claude: no cli, cannot renew")
        return
    # 去掉可能指向别的账号或 API key 的变量，保证续的就是钥匙串里这一个登录
    env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC"))}
    try:
        r = subprocess.run([exe, "-p", "/usage", "--no-session-persistence", "--strict-mcp-config",
                            "--setting-sources", ""],
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60,
                           cwd=DATA_DIR, env={**env, "PATH": path})
        log("claude: renew exit", r.returncode)
    except Exception as e:
        log("claude: renew", e)


def fetch_claude(state, retried=False):
    try:
        token, expires = claude_login()
    except Exception as e:
        log("claude: cannot read login", e)
        return
    if not token:
        log("claude: no token")
        if load("claude.json"):    # 以前查到过、现在没有登录信息，才算掉了登录
            state["claude_next"] = time.time() + BACKOFF
            login_failed("claude")
        return
    if expires and expires < time.time() + 60:
        renew_claude_login()
        retried = True
        try:
            token, expires = claude_login()
        except Exception as e:
            log("claude: cannot read login", e)
            return
        if not token or (expires and expires < time.time()):
            log("claude: still expired")   # 没续上就别拿过期令牌去查，会被限流（429）
            state["claude_next"] = time.time() + BACKOFF
            if online("api.anthropic.com"):   # 断网也会续不上，不算过期
                login_failed("claude")
            return
    req = urllib.request.Request("https://api.anthropic.com/api/oauth/usage", headers={
        "Authorization": f"Bearer {token}",
        "anthropic-beta": "oauth-2025-04-20",
        "User-Agent": "agent-widget",
    })
    del token
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            data = json.load(r)
    except urllib.error.HTTPError as e:
        log("claude: http", e.code)
        if e.code == 401:
            if not retried:        # 本地看没到期、服务器却不认：续一次再查一遍
                renew_claude_login()
                state.pop("claude_next", None)
                return fetch_claude(state, retried=True)
            login_failed("claude")
        state["claude_next"] = time.time() + BACKOFF
        return
    except Exception as e:
        log("claude:", e)
        return
    login_ok("claude")

    def win(w):
        if not isinstance(w, dict) or w.get("utilization") is None:
            return None
        return {"used_percentage": float(w["utilization"]), "resets_at": iso_to_epoch(w.get("resets_at"))}

    old = load("claude.json")
    five, seven = win(data.get("five_hour")), win(data.get("seven_day"))
    if five is None and seven is None:
        return
    save("claude.json", {
        "updated": time.time(), "source": "api", "model": old.get("model"),
        "five_hour": five or old.get("five_hour"),
        "seven_day": seven or old.get("seven_day"),
    })
    log("claude: ok", five, seven)


# ---------------- Antigravity ----------------

SVC = "/exa.language_server_pb.LanguageServerService/"
META = {"metadata": {"ideName": "antigravity", "extensionName": "antigravity", "locale": "en", "ideVersion": "unknown"}}


class LocalHTTPError(Exception):
    def __init__(self, code):
        super().__init__(f"HTTP {code}")
        self.code = code


def post_local(port, tls, token, method):
    """用系统 curl 发请求：macOS 自带的 Python 用的是老版 LibreSSL，和 Antigravity 本地服务握手会失败；
    本地服务的明文端口又只接受 HTTP/2，所以统一交给 curl。令牌通过标准输入传给 curl，不出现在进程列表里。"""
    url = f"{'https' if tls else 'http'}://127.0.0.1:{port}{SVC}{method}"
    args = ["curl", "-sS", "--max-time", "5", "-X", "POST", "-H", "@-",
            "--data-binary", json.dumps(META), "-w", "\n%{http_code}", url]
    args[1:1] = ["-k"] if tls else ["--http2-prior-knowledge"]
    headers = ("Content-Type: application/json\n"
               "Connect-Protocol-Version: 1\n"
               f"X-Codeium-Csrf-Token: {token}\n")
    r = subprocess.run(args, input=headers, capture_output=True, text=True, timeout=10)
    if r.returncode != 0:
        raise RuntimeError(f"curl exit {r.returncode}: {r.stderr.strip()[:120]}")
    body, _, code = r.stdout.rpartition("\n")
    if code != "200":
        raise LocalHTTPError(code)
    return json.loads(body)


def pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except PermissionError:
        return True
    except Exception:
        return False


def hub_candidates():
    """新版 Antigravity 会把本地服务的端口和令牌写在 ~/.gemini/antigravity/daemon/hub_<端口>.json。"""
    import glob
    out = []
    for f in sorted(glob.glob(os.path.expanduser("~/.gemini/antigravity/daemon/hub_*.json")),
                    key=os.path.getmtime, reverse=True):
        m = re.search(r"hub_(\d+)\.json$", f)
        try:
            with open(f) as fh:
                d = json.load(fh)
        except Exception:
            continue
        token = d.get("csrfToken")
        pid = d.get("pid")
        if not m or not token or (pid and not pid_alive(pid)):
            continue
        out.append({"pid": pid or 0, "token": token, "ext_port": int(m.group(1)), "hub": True, "ide": True})
    log("gemini: hub files", [(c["pid"], c["ext_port"]) for c in out])
    return out


def find_candidates():
    """找 Antigravity 的语言服务进程，取出 PID、端口和 CSRF 令牌。"""
    try:
        out = subprocess.run(["pgrep", "-fl", "(agy|language_server)"], capture_output=True, text=True,
                             timeout=5, env={**os.environ, "LC_ALL": "C"}).stdout
    except Exception:
        return []
    cands = []
    for line in out.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) < 2 or not parts[0].isdigit():
            continue
        pid, cmd = int(parts[0]), parts[1]
        low = cmd.lower()
        if not any(f in cmd for f in ("--extension_server_port", "--hub-port", "--csrf_token")):
            continue
        if "antigravity" not in low and not ("agy" in low and "--hub" in low):
            continue
        token = None
        m = re.search(r"--csrf_token[=\s]+([A-Za-z0-9-]+)", cmd)
        if m:
            token = m.group(1)
        hub = re.search(r"--hub-port[=\s]+(\d+)", cmd)
        if not token and hub:   # 新版 agy hub 把令牌放在 daemon 文件里
            try:
                with open(os.path.expanduser(f"~/.gemini/antigravity/daemon/hub_{hub.group(1)}.json")) as f:
                    d = json.load(f)
                if d.get("pid") == pid:
                    token = d.get("csrfToken")
            except Exception:
                pass
        if not token:
            continue
        pm = re.search(r"--(?:extension_server_port|hub-port)[=\s]+(\d+)", cmd)
        is_hub = bool(re.search(r"(?:^|\s)--hub(?:\s|=|$)", cmd))
        cands.append({"pid": pid, "token": token, "ext_port": int(pm.group(1)) if pm else 0, "hub": is_hub,
                      "ide": "antigravity.app" in low or "--app_data_dir" in low})
    cands.sort(key=lambda c: not c["ide"])   # 优先编辑器自己的服务
    log("gemini: process candidates", [(c["pid"], c["ext_port"]) for c in cands])
    return cands


def listening_ports(pid):
    try:
        out = subprocess.run(["lsof", "-nP", "-a", "-iTCP", "-sTCP:LISTEN", "-p", str(pid)],
                             capture_output=True, text=True, timeout=5).stdout
        return sorted({int(m) for m in re.findall(r":(\d+) \(LISTEN\)", out)})
    except Exception:
        return []


def parse_summary(data):
    quota = {}
    for g in ((data or {}).get("response") or {}).get("groups") or []:
        for b in g.get("buckets") or []:
            bid = b.get("bucketId") or b.get("bucket_id")
            if not bid or b.get("disabled"):   # 周额度用完后 5 小时那项停用，带的是旧比例
                continue
            reset = b.get("resetTime") or b.get("reset_time") or ""
            frac = b.get("remainingFraction", b.get("remaining_fraction"))
            if frac is None:   # proto3 省略了 0：有重置时间 = 用完了，没有 = 满的
                ts = iso_to_epoch(reset)
                frac = 0.0 if ts and ts > 0 else 1.0
            entry = {"remaining_fraction": float(frac)}
            if reset:
                entry["reset_time"] = reset
                if iso_to_epoch(reset):
                    entry["reset_epoch"] = iso_to_epoch(reset)
            quota[bid] = entry
    return quota


def try_conn(conn):
    data = post_local(conn["port"], conn["tls"], conn["token"], "RetrieveUserQuotaSummary")
    return parse_summary(data)


def find_agy():
    # 小组件由系统启动，PATH 里没有 Homebrew，常见位置要自己找
    return shutil.which("agy", path=os.pathsep.join(
        [os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin", os.path.expanduser("~/.local/bin")]))


def agy_usage():
    """用 agy 的 /usage 查额度（只读，不调用模型）。查不到返回 None。"""
    agy = find_agy()
    if not agy:
        return None
    try:
        r = subprocess.run([agy, "-p", "/usage", "--output-format", "json"], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=25, cwd=DATA_DIR)
        cmd = json.loads(r.stdout).get("command") or {}
        if r.returncode != 0 or cmd.get("name") != "usage":
            raise RuntimeError(f"exit {r.returncode}")
        quota = {}
        for g in cmd["data"]["groups"]:
            for b in g.get("buckets") or []:
                if not b.get("id") or b.get("disabled") or b.get("remaining_fraction") is None:   # 停用的、没给数字的都不要
                    continue
                entry = {"remaining_fraction": float(b["remaining_fraction"])}
                if iso_to_epoch(b.get("reset_time")):
                    entry.update(reset_time=b["reset_time"], reset_epoch=iso_to_epoch(b["reset_time"]))
                quota[b["id"]] = entry
        return quota or None
    except Exception as e:
        log("gemini: agy failed", e)
        return None


def fetch_gemini(state):
    conn = state.get("ag_conn")
    quota = None
    if conn:
        try:
            quota = try_conn(conn)
        except Exception as e:
            log("gemini: cached conn failed", e)
            conn = None
    if not quota:
        conn = None
        for c in hub_candidates() + find_candidates():
            ports = listening_ports(c["pid"]) if c["pid"] else []
            if c["ext_port"]:
                ports = [c["ext_port"]] + [p for p in ports if p != c["ext_port"]]
            for port in ports:
                for tls in ([False, True] if c["hub"] else [True, False]):
                    cand = {"pid": c["pid"], "port": port, "tls": tls, "token": c["token"]}
                    try:
                        q = try_conn(cand)
                    except Exception as e:
                        log(f"gemini: pid {c['pid']} port {port} {'https' if tls else 'http'} -> {e}")
                        continue
                    log(f"gemini: pid {c['pid']} port {port} {'https' if tls else 'http'} -> ok, buckets {list(q)}")
                    if q:
                        conn, quota = cand, q
                        break
                if quota:
                    break
            if quota:
                break
    state["ag_conn"] = conn
    source = "local"
    if not quota:
        source, quota = "agy", agy_usage()
    if not quota:
        log("gemini: no local server / no quota")
        return
    save("gemini.json", {"updated": time.time(), "source": source, "model": load("gemini.json").get("model"),
                         "quota": quota})
    log("gemini: ok", quota)


# ---------------- Codex（ChatGPT） ----------------

def codex_home():
    return os.path.expanduser(os.environ.get("CODEX_HOME") or "~/.codex")


def _codex_from_blob(d):
    """auth.json 和钥匙串里存的是同一种结构：tokens.access_token / tokens.account_id。"""
    if not isinstance(d, dict):
        return None
    t = d.get("tokens") or {}
    tok = t.get("access_token") or t.get("accessToken")
    if not tok:
        return None
    return tok, t.get("account_id") or t.get("accountId")


def codex_auth():
    try:
        with open(os.path.join(codex_home(), "auth.json")) as f:
            r = _codex_from_blob(json.load(f))
            if r:
                return r
    except Exception:
        pass
    if sys.platform == "darwin":   # cli_auth_credentials_store = "keyring" 时存在钥匙串
        try:
            out = subprocess.run(["security", "find-generic-password", "-s", "Codex Auth", "-w"],
                                 capture_output=True, text=True, timeout=10)
            if out.returncode == 0:
                return _codex_from_blob(json.loads(out.stdout))
        except Exception:
            pass
    return None


def parse_codex(data):
    """按窗口长度归类：一天以内算“5 小时”，更长的算“每周”。免费账号可能只有其中一个窗口。"""
    rl = (data or {}).get("rate_limit") or {}
    out = {}
    for w in (rl.get("primary_window"), rl.get("secondary_window")):
        if not isinstance(w, dict) or w.get("used_percent") is None:
            continue
        secs = w.get("limit_window_seconds") or 0
        reset = w.get("reset_at")
        if reset is None and w.get("reset_after_seconds") is not None:
            reset = time.time() + float(w["reset_after_seconds"])
        if isinstance(reset, (int, float)) and reset > 1e12:
            reset = reset / 1000
        key = "five_hour" if secs and secs <= 86400 else "weekly"
        out[key] = {"used_percentage": float(w["used_percent"]), "resets_at": reset, "window_seconds": secs}
    return out


def fetch_codex(state):
    auth = codex_auth()
    if not auth:
        log("codex: not logged in")
        if load("codex.json"):
            state["codex_next"] = time.time() + BACKOFF
            login_failed("codex")
        return
    token, account = auth
    headers = {"Authorization": f"Bearer {token}", "User-Agent": "codex-cli", "Accept": "application/json"}
    if account:
        headers["ChatGPT-Account-Id"] = account
    req = urllib.request.Request("https://chatgpt.com/backend-api/wham/usage", headers=headers)
    del token, headers
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            data = json.load(r)
    except urllib.error.HTTPError as e:
        log("codex: http", e.code)    # 401 = 令牌过期，打开一次 Codex 就会续上
        state["codex_next"] = time.time() + BACKOFF
        if e.code == 401:
            login_failed("codex")
        return
    except Exception as e:
        log("codex:", e)
        return
    login_ok("codex")
    if DEBUG:   # 调试用：保存原始返回（不含令牌），方便排查接口变化
        save("codex_last_payload.json", data)
    windows = parse_codex(data)
    if not windows:
        log("codex: no rate_limit in response", list(data) if isinstance(data, dict) else type(data))
        return
    save("codex.json", {"updated": time.time(), "source": "api", "plan": data.get("plan_type"), **windows})
    log("codex: ok", data.get("plan_type"), windows)


def main():
    state = load(STATE)
    if due(state, "claude", CLAUDE_INTERVAL):
        state["claude_last"] = time.time()
        fetch_claude(state)
    if due(state, "gemini", GEMINI_INTERVAL):
        state["gemini_last"] = time.time()
        fetch_gemini(state)
    if due(state, "codex", CODEX_INTERVAL):
        state["codex_last"] = time.time()
        fetch_codex(state)
    try:   # API 余额与月额度（只有 config.json 写了 secrets_dir 才查）
        balances.fetch(state, log, force="--force" in sys.argv)
    except Exception as e:
        log("balances:", e)
    save(STATE, state)
    sync_icloud()


if __name__ == "__main__":
    if "--force" in sys.argv:
        s = load(STATE)
        for k in ("claude_last", "claude_next", "gemini_last", "gemini_next", "codex_last", "codex_next"):
            s.pop(k, None)
        save(STATE, s)
    main()
