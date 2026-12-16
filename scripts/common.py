"""采集脚本和查询脚本共用的读写工具。数据都放在 ~/.agent-widget/。"""
import json, os, shutil, sys, tempfile, time, urllib.request

DATA_DIR = os.path.expanduser("~/.agent-widget")
ICLOUD_DIR = os.path.expanduser("~/Library/Mobile Documents/iCloud~dk~simonbs~Scriptable/Documents")
# 普通 iCloud 云盘里的 AgentWidget 文件夹：手机上用 Scriptable 的“文件书签”指向它，比依赖 Scriptable 专属文件夹更可靠
CLOUDDOCS_DIR = os.path.expanduser("~/Library/Mobile Documents/com~apple~CloudDocs/AgentWidget")
AUTH = "auth.json"   # 哪家登录过期：fetcher 写，小组件读
os.makedirs(DATA_DIR, exist_ok=True)


def load(name):
    try:
        with open(os.path.join(DATA_DIR, name)) as f:
            return json.load(f)
    except Exception:
        return {}


def save(name, obj):
    """原子写入，避免小组件读到写了一半的文件。"""
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
    with os.fdopen(fd, "w") as f:
        json.dump(obj, f)
    os.replace(tmp, os.path.join(DATA_DIR, name))


HEARTBEAT = 900   # 数字没变也每 15 分钟传一次，手机据此知道电脑这边还活着


def _strip(o):
    """比较用：去掉每次都变、但不影响显示的内容；重置时间按分钟比（接口每次返回会差零点几秒）。"""
    if isinstance(o, dict):
        return {k: round(v / 60) if k in ("resets_at", "reset_epoch") and isinstance(v, (int, float)) else _strip(v)
                for k, v in o.items() if k not in ("updated", "synced", "reset_in_seconds", "reset_time", "source")}
    return o


def _write_if_changed(folder, combined):
    # Scriptable 文件夹里用单独的名字，只有电脑写：同一个文件两边都写会起冲突，手机就一直读到自己的旧副本
    target = os.path.join(folder, "agent-usage-mac.json" if folder == ICLOUD_DIR else "agent-usage.json")
    try:
        with open(target) as f:
            old = json.load(f)
        if _same_as_sent(old, combined):
            return
    except Exception:
        pass
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
    with os.fdopen(fd, "w") as f:
        json.dump(combined, f)
    try:
        shutil.move(tmp, target)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def _same_as_sent(old, combined):
    return _strip(old) == _strip(combined) and combined["synced"] - old.get("synced", 0) < HEARTBEAT


def _push_remote(combined):
    """手机小组件在后台读 iCloud 常常来不及下载，所以再往自己的小接口放一份（worker/）。
    ~/.agent-widget/remote.json 写了 url 和 write_token 才启用。只传百分比、重置时间和是否过期。"""
    conf = load("remote.json")
    if not conf.get("url") or not conf.get("write_token"):
        return
    slim = {"synced": combined["synced"], "auth": combined["auth"]}
    for name, keys in (("claude", ("updated", "five_hour", "seven_day")), ("gemini", ("updated", "quota")),
                       ("codex", ("updated", "five_hour", "weekly"))):
        slim[name] = {k: combined[name][k] for k in keys if combined[name].get(k)}
    if _same_as_sent(load("remote_sent.json"), slim):
        return
    # 不写 User-Agent 会被 Cloudflare 当成爬虫拦掉
    req = urllib.request.Request(conf["url"], data=json.dumps(slim).encode(), method="PUT", headers={
        "Authorization": "Bearer " + conf["write_token"], "Content-Type": "application/json", "User-Agent": "agent-widget"})
    with urllib.request.urlopen(req, timeout=10):
        save("remote_sent.json", slim)


def _push_script():
    """手机装了 Scriptable 后，把小组件脚本直接放进它的 iCloud 文件夹，不用手动复制粘贴。
    只在没有、或电脑上这份更新时才写，手机上自己改过的不会被旧版盖掉。"""
    src, dst = os.path.join(DATA_DIR, "AgentUsage.js"), os.path.join(ICLOUD_DIR, "AgentUsage.js")
    if not os.path.isfile(src) or not os.path.isdir(ICLOUD_DIR):
        return
    if os.path.exists(dst) and os.path.getmtime(dst) >= os.path.getmtime(src):
        return
    fd, tmp = tempfile.mkstemp(dir=DATA_DIR)
    os.close(fd)
    try:
        with open(src, encoding="utf-8") as f:
            body = f.read()
        if os.path.exists(dst):   # 保留 Scriptable 写在最前面三行的图标和颜色
            with open(dst, encoding="utf-8") as f:
                head = f.read().split("\n", 3)[:3]
            if len(head) == 3 and head[0].startswith("// Variables used by Scriptable"):
                body = "\n".join(head) + "\n" + body
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(body)
        shutil.move(tmp, dst)
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def login_ok(name):
    """查到有效数据了，去掉这家的「登录过期」标记。"""
    d = load(AUTH)
    old = d.pop(name, None)
    if old is None:
        return
    if not old.get("expired") or review_note("recovered", NAMES.get(name, name)):
        save(AUTH, d)   # 待办那行没删成功就先留着标记，下次再删


NAMES = {"claude": "Claude", "codex": "Codex"}


def review_note(action, *args):
    """config.json 写了 review_file 才用：过期记一行，恢复删掉。成功或没启用返回 True。"""
    path = load("config.json").get("review_file")
    if not path:
        return True
    try:
        import review_note as note
        getattr(note, action)(path, *args)
        return True
    except Exception as e:
        print("review_note:", e, file=sys.stderr)
        return False


def sync_icloud():
    """同步一份到 iCloud 云盘，给 iPhone 小组件用。只在数据变化时写。
    两台 Mac 都装了的话，只让一台传：另一台在 config.json 写 "phone_sync": false。"""
    if load("config.json").get("phone_sync") is False:
        return
    combined = {"synced": time.time(), "claude": load("claude.json"), "gemini": load("gemini.json"), "codex": load("codex.json"),
                # 手机只需要知道哪家登录过期，不带次数和时间，免得每次都触发同步
                "auth": {k: "expired" for k, v in load(AUTH).items() if v.get("expired")}}
    try:
        _push_remote(combined)
    except Exception as e:
        print("remote:", e, file=sys.stderr)
    targets = []
    if os.path.isdir(ICLOUD_DIR):
        targets.append(ICLOUD_DIR)
    if os.path.isdir(os.path.dirname(CLOUDDOCS_DIR)):   # iCloud 云盘开着才建文件夹
        try:
            os.makedirs(CLOUDDOCS_DIR, exist_ok=True)
            targets.append(CLOUDDOCS_DIR)
        except Exception:
            pass
    for folder in targets:
        try:
            _write_if_changed(folder, combined)
        except Exception as e:
            print("sync:", e, file=sys.stderr)
    try:
        _push_script()
    except Exception as e:
        print("push script:", e, file=sys.stderr)
