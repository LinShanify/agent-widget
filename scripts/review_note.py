"""把「登录过期」记进一个 Markdown 待办文件，恢复后自己删掉那一行。
给放在角落里、没人看屏幕的电脑用：config.json 里写 "review_file": "文件路径" 才启用。"""
import datetime, os, subprocess, tempfile

HEAD = """# 登录失效：待你处理

> 重新登录并验证能用后删掉对应行，清零删文件。

| 服务 | 机器 | 谁发现的 | 日期 | 现象 | 要你做什么 | 在那之前停了什么 |
|---|---|---|---|---|---|---|
"""
WHO = "额度小组件（agent-widget）"


def _machine():
    try:
        return subprocess.run(["scutil", "--get", "ComputerName"], capture_output=True, text=True,
                              timeout=5).stdout.strip() or os.uname().nodename
    except Exception:
        return os.uname().nodename


def _write(path, text):
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".agent-widget-")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def _mine(line, service):
    cells = [c.strip() for c in line.split("|")]
    return len(cells) > 4 and cells[1] == service and cells[2] == _machine() and cells[3] == WHO


def _read(path):
    """文件不存在返回 None；读不了就让异常抛出去，绝不当成空文件覆盖。"""
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except FileNotFoundError:
        return None


def expired(path, service, how):
    path = os.path.expanduser(path)
    text = _read(path)
    if text is None:
        text = HEAD
    if any(_mine(l, service) for l in text.splitlines()):
        return
    row = f"| {service} | {_machine()} | {WHO} | {datetime.date.today()} | 登录过期，额度查不到 | {how} | 手机小组件的 {service} 额度 |"
    lines = text.rstrip("\n").split("\n")
    last = max((i for i, l in enumerate(lines) if l.startswith("|")), default=None)
    if last is None or lines[last].count("|") != row.count("|"):   # 别人写的格式不一样，另起一张表
        lines += [""] + HEAD.rstrip("\n").split("\n")[-2:] + [row]
    else:
        lines.insert(last + 1, row)
    _write(path, "\n".join(lines) + "\n")


def recovered(path, service):
    path = os.path.expanduser(path)
    text = _read(path)
    if text is None:
        return
    lines = text.splitlines()
    kept = [l for l in lines if not _mine(l, service)]
    if len(kept) == len(lines):
        return
    new = "\n".join(kept) + "\n"
    if new.strip() == HEAD.strip():
        os.remove(path)   # 只剩表头，没有别的内容了
    else:
        _write(path, new)
