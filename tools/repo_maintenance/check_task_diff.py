#!/usr/bin/env python3
"""核对小任务开工前后的文件差异，保留共享工作区已有改动。"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import sys


def git(repo, *args):
    """只读查询 Git，避免刷新共享索引。"""
    return subprocess.check_output(["git", "--no-optional-locks", "-C", str(repo), *args])


def fingerprint(path):
    """记录内容和权限，缺失与符号链接分别处理，不跟随链接。"""
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return None
    if stat.S_ISLNK(mode):
        return ["link", os.readlink(path)]
    if not stat.S_ISREG(mode):
        raise ValueError(f"不能为此路径建立文件基线：{path}")
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return [stat.S_IMODE(mode), digest.hexdigest()]


def watched_files(path):
    """递归盘点指定的产物根，根尚未创建时允许以空基线开工。"""
    try:
        mode = path.lstat().st_mode
    except FileNotFoundError:
        return
    if stat.S_ISDIR(mode):
        for child in path.iterdir():
            yield from watched_files(child)
    else:
        yield path


def snapshot(repo, watch):
    """采集 Git 未提交文件和指定产物根，记录 HEAD 和索引防止基线漂移。"""
    status = git(repo, "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all")
    paths = {repo / os.fsdecode(row[3:]) for row in status.split(b"\0") if row}
    for root in watch:
        paths.update(watched_files(Path(root)))
    return {
        "repo": str(repo),
        "watch": watch,
        "head": git(repo, "rev-parse", "--verify", "HEAD").decode().strip(),
        "index": hashlib.sha256(git(repo, "ls-files", "--stage", "-z")).hexdigest(),
        "files": {str(path): fingerprint(path) for path in sorted(paths)},
    }


def absolute(repo, path):
    """统一父路径（如 macOS 的 /tmp），保留末级符号链接自身。"""
    normalized = Path(os.path.abspath(repo / path))
    return str(normalized.parent.resolve() / normalized.name)


def main():
    """在写锁内采集或比对，越界和快照失败均返回非零退出码。"""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", required=True, type=Path)
    commands = parser.add_subparsers(dest="command", required=True)
    before = commands.add_parser("snapshot")
    before.add_argument("baseline", type=Path)
    before.add_argument("--watch", action="append", default=[])
    after = commands.add_parser("check")
    after.add_argument("baseline", type=Path)
    after.add_argument("--allow", action="append", required=True)
    args = parser.parse_args()

    try:
        repo = Path(os.fsdecode(git(args.repo, "rev-parse", "--show-toplevel")).rstrip("\n"))
        if args.command == "snapshot":
            roots = sorted({absolute(repo, path) for path in args.watch})
            record = snapshot(repo, roots)
            with args.baseline.open("x", encoding="utf-8") as target:
                json.dump(record, target, ensure_ascii=True)
            print(f"基线已保存 {args.baseline}")
            return 0

        baseline = json.loads(args.baseline.read_text(encoding="utf-8"))
        if str(repo) != baseline["repo"]:
            raise ValueError("基线属于其他工作区")
        current = snapshot(repo, baseline["watch"])
        if any(baseline[key] != current[key] for key in ("head", "index")):
            raise ValueError("HEAD 或暂存区已变化，需要核对任务归属")

        allowed = {absolute(repo, path) for path in args.allow}
        watched = [Path(root) for root in baseline["watch"]]
        for target in map(Path, sorted(allowed)):
            if any(target == root or root in target.parents for root in watched):
                continue
            if repo not in target.parents:
                raise ValueError(f"仓外白名单文件未纳入 --watch：{target}")
            result = subprocess.run(
                ["git", "-C", str(repo), "check-ignore", "--quiet", "--", str(target)],
                check=False,
            )
            if result.returncode != 1:
                raise ValueError(f"白名单文件被 Git 忽略或无法检查，请核对 --watch：{target}")

        # 状态从有差异回到干净也算变化，避免漏掉覆盖已有未提交改动。
        old, new = baseline["files"], current["files"]
        missing = object()
        changed = sorted(
            path for path in old.keys() | new.keys()
            if old.get(path, missing) != new.get(path, missing)
        )
        outside = sorted(set(changed) - allowed)
        print(json.dumps({"changed": changed, "outsideAllowlist": outside}, ensure_ascii=True))
        return 1 if outside else 0
    except (KeyError, OSError, ValueError, subprocess.CalledProcessError) as error:
        print(f"白名单核对未完成：{error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
