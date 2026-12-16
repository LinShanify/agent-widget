#!/bin/bash
# 后台版：不装窗口，只在一台常开的 Mac 上每 5 分钟查额度，经 iCloud 传给 iPhone。
# 用法：bash install-background.sh [登录过期时要记到的 Markdown 文件]
# 另一台有窗口的 Mac 要在 ~/.agent-widget/config.json 加 "phone_sync": false，免得两台抢着写。
set -e
cd "$(dirname "$0")"
D="$HOME/.agent-widget"; mkdir -p "$D" "$HOME/Library/LaunchAgents"
cp scripts/common.py scripts/fetcher.py scripts/balances.py scripts/review_note.py ios/AgentUsage.js "$D/"
REVIEW="$1" python3 - "$D/config.json" <<'PY'
import json, os, sys
p = sys.argv[1]
try:
    c = json.load(open(p))
except FileNotFoundError:
    c = {}
c["phone_sync"] = True
if os.environ.get("REVIEW"):
    c["review_file"] = os.environ["REVIEW"]
json.dump(c, open(p, "w"), ensure_ascii=False, indent=2)
PY
# 后台脚本写 iCloud 要「完全磁盘访问权限」，权限认的是真实的 Python 程序，不是 /usr/bin/python3 这个转发壳
PY="$(/usr/bin/python3 -c 'import os, sys; print(os.path.realpath(sys.executable))')"
L=io.github.eros69991-beep.agentwidget.background
P="$HOME/Library/LaunchAgents/$L.plist"
cat > "$P" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$L</string>
  <key>ProgramArguments</key><array><string>$PY</string><string>$D/fetcher.py</string></array>
  <key>StandardErrorPath</key><string>$D/background.log</string>
  <key>RunAtLoad</key><true/>
  <key>StartInterval</key><integer>300</integer>
</dict></plist>
PL
launchctl bootout "gui/$(id -u)/$L" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$P"
echo "装好了，每 5 分钟查一次。平时没有日志，出错才写：$D/background.log"
echo "日志里出现 Operation not permitted，就到 系统设置 → 隐私与安全性 → 完全磁盘访问权限，加上："
echo "  $PY"
