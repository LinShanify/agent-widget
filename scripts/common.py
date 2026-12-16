"""采集脚本和查询脚本共用的读写工具。数据都放在 ~/.agent-widget/。"""
import json, os, shutil, sys, tempfile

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


def _strip(o):
    if isinstance(o, dict):
        return {k: _strip(v) for k, v in o.items() if k not in ("updated", "reset_in_seconds", "source")}
    return o


def _write_if_changed(folder, combined):
    target = os.path.join(folder, "agent-usage.json")
    try:
        with open(target) as f:
            if _strip(json.load(f)) == _strip(combined):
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
        shutil.copyfile(src, tmp)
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
    combined = {"claude": load("claude.json"), "gemini": load("gemini.json"), "codex": load("codex.json"),
                # 手机只需要知道哪家登录过期，不带次数和时间，免得每次都触发同步
                "auth": {k: "expired" for k, v in load(AUTH).items() if v.get("expired")}}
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
