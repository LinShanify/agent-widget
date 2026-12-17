# Agent 额度小组件

把 **Claude**、**Gemini（Antigravity）** 和 **ChatGPT（Codex）** 还剩多少额度，做成苹果电量那样的圆环，放在 **Mac / Windows 桌面**和 **iPhone 主屏幕**上。

iPhone 版的 Claude 和 Codex 也可以**不用电脑，手机自己查**。

用 AI 写东西写到一半，突然提示“额度用完了”？装上这个，一眼就能看到每家还剩多少、多久后恢复。

**Mac 桌面**

![Mac 效果图](docs/screenshot.png)

**Windows 桌面**

![Windows 效果图](docs/windows.png)

- 圆环越满，剩得越多；**剩余不到 20% 时圆环变红**
- 每个圆环下面的小字是**多久后恢复**
- 在 AI 里正常聊天，圆环会自己更新，不用管它
- 开机自动启动；按住可以拖到任意位置；右键可以“立即刷新”或“退出”
- Mac 版还有**菜单栏图标**和**灵动岛模式**（拖到屏幕顶部正中，就变成一条贴着刘海的黑色小胶囊），见 [Mac 的菜单栏图标和灵动岛](#mac-的菜单栏图标和灵动岛)
- **用哪家就显示哪家**：只用 Claude 就只显示 Claude，三家都用就都显示
- 免费、开源，**不收集任何数据**，所有东西都在你自己的设备上

---

## 目录

- [圆环是什么意思](#圆环是什么意思)
- [使用前提（先看这里）](#使用前提先看这里)
- [安装：Mac](#安装mac)
- [Mac 的菜单栏图标和灵动岛](#mac-的菜单栏图标和灵动岛)
- [安装：Windows](#安装windows)
- [iPhone 小组件](#iphone-小组件)
- [只显示其中几家 / 调整顺序](#只显示其中几家--调整顺序)
- [常见问题](#常见问题)
- [隐私和原理](#隐私和原理)
- [卸载](#卸载)

---

## 圆环是什么意思

| 圆环 | 意思 |
| --- | --- |
| 电量（绿色） | 电脑或手机的电量，充电时显示闪电。台式机没有电池就不显示 |
| Claude 5h（橙色） | Claude 每 5 小时的额度还剩多少 |
| Claude 7天（橙色） | Claude 每周的额度还剩多少 |
| Gemini 5h（蓝色） | Antigravity 里 Gemini 每 5 小时的额度还剩多少 |
| Gemini 周（蓝色） | Antigravity 里 Gemini 每周的额度还剩多少 |
| AG 5h / AG 周（浅橙） | Antigravity 里 Claude 模型的额度（与上面 Claude 订阅是两个额度池）。只有 Antigravity 返回了 Claude 的额度才显示 |
| Codex 5h（银灰） | Codex 每 5 小时的额度还剩多少 |
| Codex 周（银灰） | Codex 每周的额度还剩多少 |

数字是**剩余**的百分比，不是已经用掉的。“—” 表示还没拿到数据。

---

## 使用前提（先看这里）

三家不用全都有，**有哪家就显示哪家**。

- **Claude**：需要 Claude **Pro 或 Max 订阅**，并且在 **Claude Code** 里登录过一次（在终端里输入 `claude`，按提示登录）。
  Claude 网页版、桌面版和 Claude Code 用的是同一份额度，所以在哪里聊天都会算进去。
- **Gemini**：需要安装并登录 **Antigravity 应用**，用的时候开着（数据是从它那里读的）。Mac 上装了并登录过 Antigravity 命令行版 `agy` 的话，**应用不开也能查**（查额度不消耗额度）。
- **Codex（ChatGPT）**：需要用 **ChatGPT 账号**登录过 Codex，免费账号也可以。推荐用命令行版：装好后在终端里运行 `codex login`，按提示登录。
  🧪 **实验功能**：作者还没用真实账号测过 Codex 的额度。如果圆环一直不出现或数字不对，请按「常见问题」里的方法导出日志，发到 GitHub Issues。

⚠️ **用中转站、第三方 API key 的，额度圆环会一直显示“—”**。这个工具只支持官方订阅账号。

---

## 安装：Mac

需要 **macOS 14 或更高版本**。

**第 1 步：装苹果命令行工具**（只需要装一次）

打开“终端”应用（在“启动台 → 其他”里，或者按 ⌘ + 空格 搜索“终端”），粘贴下面这行，按回车，然后按弹窗提示安装：

```bash
xcode-select --install
```

如果提示 already installed，说明已经装过了，直接下一步。

**第 2 步：下载本项目**

点本页上方绿色的 **Code** 按钮 → **Download ZIP**。下载后双击解压，会得到一个 `agent-widget-main` 文件夹。

> GitHub 打不开或下载很慢，可以让朋友把压缩包发给你，效果一样。

**第 3 步：安装**

打开 `agent-widget-main` 文件夹，双击 **`安装.command`**。

如果提示“无法验证开发者”：点“完成”，打开 **系统设置 → 隐私与安全性**，往下滑找到它，点 **仍要打开**。

也可以在终端里粘贴这行，按回车（默认压缩包解压在“下载”文件夹里）：

```bash
cd ~/Downloads/agent-widget-main && bash install.sh
```

安装过程中如果弹出“security 想要访问钥匙串中的 Claude Code-credentials”，请点 **始终允许**（原因见「隐私和原理」）。用了 Codex 的话，可能还会弹一次 “Codex Auth”，同样点始终允许。

装好后，桌面右上角会出现小组件，屏幕右上角的菜单栏里也会多一个小图标。

---

## Mac 的菜单栏图标和灵动岛

Mac 版有三种显示方式，随时可以换，换了之后会记住，重启电脑也一样：

| 方式 | 样子 |
|---|---|
| **桌面小组件**（默认） | 桌面上一排圆环，和以前一样 |
| **灵动岛** | 屏幕顶部正中一条黑色小胶囊，鼠标移上去展开成一排圆环 |
| **只用菜单栏** | 桌面上什么都没有，只留菜单栏里的小图标 |

**菜单栏图标**

- 右上角菜单栏里会多一个小图标，后面跟着一个数字，比如 `✳ 72%`：这是**第一家 AI 的 5 小时额度还剩多少**（第一家是哪家，按小组件上从左往右的顺序）。
- **左键点一下**：弹出完整的圆环。下面有一排按钮，可以切换“桌面 / 灵动岛 / 只用菜单栏”，或者刷新、退出。
- **右键点一下**：弹出菜单，也能切换显示方式。

**灵动岛模式**

- **进入**：按住桌面小组件，拖到**屏幕顶部正中**（菜单栏下面一点）再松手，它会自己吸上去，变成一条黑色小胶囊。也可以在菜单栏图标里选“灵动岛模式”。
- **看详细**：鼠标移到小胶囊上就展开，移出面板立即收起。收起后，只有小胶囊能再次触发展开。
- **退出**：鼠标移上去展开后，按住它**往下拖**一段再松手，就变回桌面小组件，放在你松手的地方。也可以在菜单栏图标里选“显示桌面小组件”。
- 有刘海的 MacBook：小胶囊会包住刘海，左边是小圆环，右边是数字。没刘海的 Mac：小胶囊盖在菜单栏正中间。
- 看视频、用全屏应用时，小胶囊会自动藏起来，不会挡画面。
- 接了外接显示器：拖到哪块屏幕顶上，就吸在哪块屏幕上。

**菜单栏图标不见了？**

有刘海的 MacBook，菜单栏右边图标太多时，多出来的会被刘海挡住——这是 macOS 自己的限制，所有应用都一样。可以按住 ⌘ 把不常用的图标拖出菜单栏，或者少开几个常驻菜单栏的应用。

如果正好在“只用菜单栏”模式下图标又被挡住了：在“应用程序”文件夹（你的用户文件夹里那个）里**再双击一次 AgentWidget**，桌面小组件就会回来。

---

## 安装：Windows

需要 **Windows 10 或 11**。不用另外装任何软件，系统自带的东西就够了。

**第 1 步：下载本项目**

点本页上方绿色的 **Code** 按钮 → **Download ZIP**。下载后右键压缩包 → **全部解压缩**。

**第 2 步：安装**

打开解压出来的文件夹，进入 **`windows`** 文件夹，双击 **`安装.bat`**。

- 如果弹出蓝色的“Windows 已保护你的电脑”：点 **更多信息** → **仍要运行**。这是因为文件是从网上下载的，不是程序有问题。
- 会弹出一个黑色窗口，看到“安装完成”就好了，按任意键关掉。

装好后，桌面右上角会出现小组件。

> 安装时会在你的电脑上现场编译出小组件程序。个别杀毒软件可能会误报（因为程序没有付费签名，又会读取 AI 的登录文件）。代码全部公开在 `windows/AgentWidget.cs`，可以自己检查。

**`windows` 文件夹里的几个文件**

| 文件 | 干什么用 |
| --- | --- |
| `安装.bat` | 安装，也用来更新到新版本 |
| `卸载.bat` | 卸载 |
| `排查问题.bat` | 圆环一直显示“—”时用，会弹出一份日志 |
| `演示数据.bat` | 还没装任何 AI、只想先看看效果：填入一组假数据 |
| `清除演示数据.bat` | 删掉上面的假数据（真数据不受影响） |

---

## iPhone 小组件

iPhone 上的小组件有两种拿数据的方式，可以一起用：

| | 方式 A：电脑同步 | 方式 B：手机直连（不用电脑） |
| --- | --- | --- |
| Claude | ✅ | ✅ 打开 Scriptable 运行时刷新 |
| Gemini | ✅ | ❌ 只能靠电脑 |
| Codex | ✅ | ✅ 小组件在后台自己刷新 |

两种方式都开了的话，哪边的数据更新就显示哪边的。

固定显示四个：Claude、Gemini、AG（Antigravity 里的 Claude / GPT）、Codex。外圈是每周，内圈是 5 小时；账号没有的窗口不画。某家登录过期会标红字「登录过期」。

### 第 1 步：装 Scriptable 和脚本

**有 Mac 的**：iPhone 装好 **Scriptable** 并打开一次，开着 iCloud。Mac 会自动把 **AgentUsage** 脚本和数据放进 Scriptable 的 iCloud 文件夹，第 2 步也不用做，直接到第 3 步。Mac 上看不到脚本同步过去的，按下面手动装：

1. iPhone 上安装免费的 **Scriptable** 应用（App Store 里搜 Scriptable）。
2. 在 iPhone 浏览器里打开本项目的 [`ios/AgentUsage.js`](ios/AgentUsage.js)，点右上角的 **Raw**，全选、复制。
3. 打开 Scriptable，点 **+** 新建脚本，粘贴进去。
4. 点最上面的标题，把名字改成 **AgentUsage**。

### 第 2 步：选数据来源（A、B 选一个或都用）

**方式 A：电脑同步**

需要一台装好本小组件的 Mac 或 Windows 电脑，电脑和 iPhone 登录**同一个 Apple ID**，并且都打开了 **iCloud 云盘**。Windows 电脑要先装 **iCloud for Windows**（微软商店里免费下载），登录后勾选“iCloud 云盘”。

1. 电脑上的小组件运行几分钟后，iPhone 的“文件”应用 → iCloud 云盘里会出现一个 **AgentWidget** 文件夹，里面有 `agent-usage.json`。
2. 打开 Scriptable → 左上角的 **设置** → **File Bookmarks** → 添加一个书签 → 选择 iCloud 云盘里的 **AgentWidget** 文件夹 → 书签名字填 **`AgentWidget`**（大小写要一样）。

**方式 B：手机直连（不用电脑）**

1. 在 Scriptable 里点 **AgentUsage** 运行，会弹出一个菜单，选 **开启 Codex 手机直连（登录 ChatGPT）**。
2. 会打开 ChatGPT 的网页，**用邮箱登录**（Google、Apple 登录在这个网页里多半用不了）。登录好以后点左上角关掉网页。
3. 弹出“Codex 手机直连已开启”就成功了。
4. Claude 也一样：菜单里选 **开启 Claude 手机直连（登录 Claude）**，用邮箱登录 claude.ai。需要 Pro 或 Max 订阅。

几点说明：

- **Codex** 开启后，小组件会在后台自己刷新。ChatGPT 的登录大约 **10 天**过期（作者用免费账号实测），过期后小组件底部会出现一行红字提示，打开 Scriptable 运行一次 AgentUsage、选“刷新并预览”就续上了。
- **Claude** 只在你打开 Scriptable 运行 AgentUsage 时刷新，小组件显示最近一次的结果（Claude 网页的登录凭证读不到，没法在后台刷新）。
- 不想用了：运行 AgentUsage，菜单里选 **关闭手机直连**。

### 第 3 步：放到主屏幕或锁屏

- **主屏幕**：长按主屏幕空白处 → 左上角“编辑” → 添加小组件 → 找到 **Scriptable** → 选**中号** → 添加。然后长按这个小组件 → **编辑小组件** → Script 选 **AgentUsage**。
- **锁屏**：长按锁屏 → 自定 → 锁定屏幕 → 添加小组件 → Scriptable，同样选 AgentUsage。
  长方形显示四个，圆形显示第一个，日期那一行显示四个数字。数字取两个窗口里更低的那个。

### 有一台常开的 Mac：让它负责给手机传

平时用的电脑会合盖、断网，手机上的数字就停了。有一台常开的 Mac（登录同一个 Apple ID，也登录过 Claude Code、Codex，开着 Antigravity）的话，在那台上装后台版，没有窗口：

```bash
bash install-background.sh
```

然后在平时用的那台电脑的 `~/.agent-widget/config.json` 里加 `"phone_sync": false`，它就只管自己的小组件，不再往手机传。

手机收不到数据的话，看 `~/.agent-widget/background.log`：出现 `Operation not permitted`，是后台脚本没有写 iCloud 的权限。到 **系统设置 → 隐私与安全性 → 完全磁盘访问权限** 加上安装时最后打印的那个 Python。

后面可以再跟一个 Markdown 文件的路径：哪家登录过期就在里面记一行，恢复后自动删掉。

### 可选：走网络取数据，后台刷新更稳

小组件在后台读 iCloud 时，新文件常常来不及下载，数字会慢半拍。有 Cloudflare 账号的话，可以放一个自己的小接口（`worker/`，免费档够用）：

1. 在 `worker/` 里运行 `npx wrangler kv namespace create agent-usage`，把打印出的 id 换进 `wrangler.toml`，再运行 `npx wrangler deploy`。
2. 想两个长的随机字符串，分别用 `npx wrangler secret put READ_TOKEN` 和 `npx wrangler secret put WRITE_TOKEN` 存进去。
3. 负责传数据的那台电脑上新建 `~/.agent-widget/remote.json`：`{"url": "https://….workers.dev/usage", "write_token": "写密钥"}`。
4. 在 Scriptable 的 iCloud 文件夹里放一个 `agent-usage-setup.json`：`{"url": "同一个地址", "token": "读密钥"}`，然后在手机上运行一次 AgentUsage。脚本把密钥存进手机钥匙串，并删掉这个文件。

接口上只有各家剩余百分比、重置时间和是否登录过期，没有账号和密码。取不到时自动退回 iCloud。

### 要知道的几件事

- 小组件多久刷新一次是 iPhone 系统决定的，一般十几分钟到半小时一次。**打开 Scriptable 运行一次 AgentUsage，会马上刷新**。
- 用电脑同步时，**电脑关机或睡眠，手机上的数字就不会变**。
- 一次没读到 iCloud 时，会显示手机上存的上一份数据。超过 1 小时没收到新数据，底部会写“数据停在几小时前”。
- 一直显示“还没有数据”：用电脑同步的，检查 iCloud 云盘里 AgentWidget 文件夹在不在、书签名字对不对；用手机直连的，运行 AgentUsage 重新开启一次。

---

## 只显示其中几家 / 调整顺序

默认是自动的：哪家有数据就显示哪家，再加上电量。想自己决定显示哪几家、按什么顺序：

**Mac**：打开“终端”，粘贴这行回车（按你想要的顺序写，`mac` 是电量，不想要就去掉）：

```bash
echo '{"show": ["mac", "claude", "codex"]}' > ~/.agent-widget/config.json
```

**Windows**：在开始菜单搜索 **PowerShell** 打开，粘贴这行回车（`pc` 是电量）：

```powershell
'{"show": ["pc", "claude", "codex"]}' | Set-Content "$env:USERPROFILE\.agent-widget\config.json"
```

几秒后生效。想恢复自动，把 `.agent-widget` 文件夹里的 `config.json` 删掉就行。

**iPhone**：长按小组件 → **编辑小组件** → **Parameter** 一栏填名字，用空格隔开，比如 `codex claude`，或者只填 `codex`。清空就是四个全放。

能填的名字：`claude`、`gemini`、`agclaude`（Antigravity 里的 Claude，Mac 和 iPhone）、`codex`，以及电量（Mac 填 `mac`，Windows 填 `pc`；iPhone 版不放电量）。

---

## 常见问题

**圆环一直显示“—”**

- **Claude**：确认是官方 Pro / Max 订阅，并且在终端里运行过 `claude` 登录。
- **Gemini**：确认 Antigravity 应用开着，并且已经登录。
- **Codex**：确认用 ChatGPT 账号登录过 Codex（不是用 API key 登录）。
- 右键小组件 →“立即刷新”，等几秒再看。

还不行的话，导出一份日志发到 GitHub Issues（日志里只有“成功/失败”和原因，**没有登录令牌**）：

- **Mac**：在终端运行
  ```bash
  AGENT_WIDGET_DEBUG=1 python3 ~/.agent-widget/fetcher.py --force
  ```
- **Windows**：双击 `windows` 文件夹里的 `排查问题.bat`，会自动弹出日志。

**Claude 圆环很久不动了**

Claude Code 的登录令牌约 8 小时到期。Mac 版会在到期时自动让命令行版 `claude` 跑一次 `/usage` 续上（本地命令，不耗额度），不用管它。

真的续不上时（比如登录被注销），圆环显示「—」，下面标红字「登录过期」，同时弹一条 Mac 通知，之后每天提醒一次。Claude 在终端运行 `claude auth login`，Codex 打开一次 Codex 就恢复。

**多久更新一次？**

每 5 分钟查一次（太频繁会被限制），想马上看就右键“立即刷新”。电脑睡眠时不查。Windows 版仍是 Claude、Codex 每 2 分钟，Gemini 每分钟。

**小组件挡住了别的东西**

按住小组件拖到别的位置，位置会被记住。Mac 也可以换成灵动岛或只用菜单栏，见 [Mac 的菜单栏图标和灵动岛](#mac-的菜单栏图标和灵动岛)。

**换了新版本怎么更新？**

重新下载 ZIP，再装一次就行（Mac 双击 `安装.command`，Windows 双击 `安装.bat`），会自动覆盖旧版本。

---

## 隐私和原理

这个工具**不收集任何数据，也没有服务器**，所有东西都在你自己的设备上（自己开了上面的小接口时，额度数字会放到你自己的 Cloudflare 账号里）。电脑上读取的登录令牌只在内存里用一次，**不保存、不打印、不发给其他地方**。

Mac 版在 Claude 令牌到期时，会让你装的官方命令行 `claude` 自己续一次登录；续期由官方程序完成，本工具不碰刷新令牌。Codex 的登录只读，从不刷新。

| | Mac | Windows | 查询地址 |
| --- | --- | --- | --- |
| Claude | 钥匙串里的 “Claude Code-credentials” | `%USERPROFILE%\.claude\.credentials.json` | Anthropic 官方 `api.anthropic.com` |
| Codex | `~/.codex/auth.json` 或钥匙串里的 “Codex Auth” | `%USERPROFILE%\.codex\auth.json` 或凭据管理器 | OpenAI 官方 `chatgpt.com` |
| Gemini | Antigravity 开在本机的服务 | 同左 | 只连 `127.0.0.1`（你自己的电脑）；Mac 上应用没开时，由官方命令行 `agy` 自己去查 |

- 查到的额度存在 `.agent-widget` 文件夹里（Mac 在 `~/.agent-widget`，Windows 在 `%USERPROFILE%\.agent-widget`），并同步一份到 iCloud 云盘的 `AgentWidget` 文件夹给 iPhone 用。
- **iPhone 手机直连**：
  - 登录是在 Scriptable 自带的网页里，直接打开 ChatGPT、Claude 的官方网站，账号密码由你自己输入，脚本拿不到。
  - **Codex**：为了让小组件在后台刷新，会把 ChatGPT 网页的访问令牌存进**这台 iPhone 的钥匙串**（只在本机，不同步、不发给其他地方），只用来向 `chatgpt.com` 查额度。菜单里选“关闭手机直连”会删除它。
  - **Claude**：不保存任何登录凭证，只在已经登录的网页里查一次额度。
  - 手机查到的额度存在 Scriptable 的 iCloud 文件夹里（`agent-usage-phone.json`）。
- Mac 版安装时还会把 Claude Code 和 Antigravity 命令行版（`agy`）的状态栏接到本工具上，作为备用数据来源。如果你原来设置过状态栏，原来的显示会保留；配置文件会先备份，卸载时自动还原。

⚠️ 这三个查询接口都是**非官方的**（没有公开文档），官方更新后可能失效。失效时小组件不会崩，只是对应的圆环显示“—”，等本项目更新即可。

---

## 卸载

- **Mac**：双击 `卸载.command`，或在终端运行 `cd ~/Downloads/agent-widget-main && bash uninstall.sh`
- **Windows**：双击 `windows` 文件夹里的 `卸载.bat`
- **iPhone**：开过手机直连的，先运行 AgentUsage 选“关闭手机直连”（会删掉手机上存的登录令牌），再删掉主屏幕上的小组件和 Scriptable 里的 AgentUsage 脚本

电脑上卸载会删掉小组件、开机启动和 `.agent-widget` 数据文件夹。iCloud 云盘里的 `AgentWidget` 文件夹不会动，不需要的话可以自己删掉。

---

## 项目里都有什么

| 位置 | 内容 |
| --- | --- |
| `Sources/main.swift` | Mac 小组件界面 |
| `scripts/fetcher.py` | Mac 查询额度 |
| `scripts/collector.py` | Mac 状态栏采集（备用数据来源） |
| `windows/AgentWidget.cs` | Windows 版（界面和查询都在这一个文件里） |
| `ios/AgentUsage.js` | iPhone 小组件（Scriptable 脚本） |

## 许可

MIT，随便用，保留署名即可。作者：Kai
