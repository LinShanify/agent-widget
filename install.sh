#!/bin/bash
# Agent 额度小组件 安装脚本
set -e
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null || ! command -v python3 >/dev/null; then
  echo "缺少苹果命令行工具。请先在终端运行下面这条命令，装好后再重新安装："
  echo "    xcode-select --install"
  exit 1
fi

echo "1/5 编译小组件…"
bash build.sh

echo "2/5 安装查询脚本…"
mkdir -p "$HOME/.agent-widget"
cp scripts/common.py scripts/collector.py scripts/fetcher.py scripts/balances.py scripts/review_note.py ios/AgentUsage.js "$HOME/.agent-widget/"
chmod +x "$HOME/.agent-widget/collector.py" "$HOME/.agent-widget/fetcher.py"

echo "3/5 配置状态栏（备用数据来源）…"
if [ -d "$HOME/.claude" ]; then
  python3 scripts/configure.py "$HOME/.claude/settings.json" \
    "python3 $HOME/.agent-widget/collector.py claude" "$HOME/.agent-widget/prev_claude.txt"
else
  echo "  没有检测到 Claude Code，跳过"
fi
if [ -d "$HOME/.gemini/antigravity-cli" ]; then
  python3 scripts/configure.py "$HOME/.gemini/antigravity-cli/settings.json" \
    "python3 $HOME/.agent-widget/collector.py gemini" "$HOME/.agent-widget/prev_gemini.txt"
else
  echo "  没有检测到 Antigravity 命令行版（agy），跳过（不影响使用）"
fi

echo "4/5 安装应用并设置开机启动…"
mkdir -p "$HOME/Applications"
pkill -x AgentWidget 2>/dev/null || true
rm -rf "$HOME/Applications/AgentWidget.app"
cp -R build/AgentWidget.app "$HOME/Applications/"
LABEL=io.github.eros69991-beep.agentwidget
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$HOME/Applications/AgentWidget.app/Contents/MacOS/AgentWidget</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
PL
# 清理早期版本留下的启动项
OLD="$HOME/Library/LaunchAgents/com.eros.agentwidget.plist"
[ -f "$OLD" ] && { launchctl bootout "gui/$(id -u)" "$OLD" 2>/dev/null || true; rm -f "$OLD"; }

echo "5/5 第一次查询额度…"
echo "  如果弹出“security 想要访问钥匙串中的 Claude Code-credentials”，请点【始终允许】。"
echo "  这是读取 Claude Code 的登录令牌，只在本机使用，详见 README 的「隐私」一节。"
python3 "$HOME/.agent-widget/fetcher.py" --force || true

launchctl bootout "gui/$(id -u)" "$PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo ""
echo "安装完成。桌面右上角会出现小组件：拖动可以移动位置，右键可以刷新或退出。"
echo "菜单栏里也有一个小图标；把小组件拖到屏幕顶部正中松手，会变成灵动岛。"
