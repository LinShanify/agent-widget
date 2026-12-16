#!/usr/bin/env python3
"""状态栏采集器：Claude Code / Antigravity CLI 每次刷新状态栏时调用。
从状态栏数据里取额度写进 ~/.agent-widget/；如果你原来有自己的状态栏命令，会原样调用它。"""
import json, os, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from common import DATA_DIR, load, login_ok, save, sync_icloud

kind = sys.argv[1] if len(sys.argv) > 1 else "claude"
raw = sys.stdin.read()
try:
    p = json.loads(raw)
except Exception:
    p = {}

m = p.get("model")
model = m.get("display_name") if isinstance(m, dict) else m
now = time.time()

try:
    if kind == "claude":
        rl = p.get("rate_limits") or {}
        if rl:
            login_ok("claude")
            old = load("claude.json")
            save("claude.json", {
                "updated": now, "source": "statusline", "model": model or old.get("model"),
                # 某个窗口暂时缺失时保留上一次的值（重置时间过了小组件会当作 100%）
                "five_hour": rl.get("five_hour") or old.get("five_hour"),
                "seven_day": rl.get("seven_day") or old.get("seven_day"),
            })
    else:
        if os.environ.get("AGENT_WIDGET_DEBUG"):
            save("gemini_last_payload.json", p)   # 调试用：保存原始数据
        q = p.get("quota")
        if q:
            save("gemini.json", {"updated": now, "source": "statusline", "model": model, "quota": q})
    sync_icloud()
except Exception:
    pass

prev = os.path.join(DATA_DIR, f"prev_{kind}.txt")
if os.path.exists(prev):
    cmd = open(prev).read().strip()
    if cmd:
        try:
            r = subprocess.run(cmd, shell=True, input=raw, capture_output=True, text=True, timeout=5)
            sys.stdout.write(r.stdout)
            sys.exit(0)
        except Exception:
            pass
print(model or "")
