#!/usr/bin/env python3
"""按模块从 git log 计算下一个八位提交编号。"""

import argparse
import re
import subprocess
import sys
from pathlib import Path

MODULES = {
    "210": "项目总览、主文档索引、研发入口",
    "220": "架构与边界、工程骨架、目录结构",
    "230": "协作与执行、提交规则、文档与仓库工具",
    "240": "方案与玩法设计：doc/方案与数据/（草案与稳定稿）",
    "250": "数值、配表、数据方案",
    "260": "迭代记录",
    "270": "客户端工程与逻辑",
    "280": "表现与资源",
    "290": "服务端与协议",
    "610": "通用工程初始化、跨模块、无法归类",
}

TITLE_RE = re.compile(r"^\[(\d{8})\]")
PEER_REPOSITORIES = {"CapyTavernClient": "CapyTavernRes", "CapyTavernRes": "CapyTavernClient"}


# 解析目标工作树的 Git 根目录，避免把同级空目录误识别成另一个仓库。
def repo_root(directory):
    output = subprocess.check_output(
        ["git", "-C", str(directory), "rev-parse", "--show-toplevel"],
        stderr=subprocess.PIPE,
        text=True,
    )
    return Path(output.strip()).resolve()


# 读取当前仓全部可见引用的标题，读取失败时交由调用方终止取号。
def read_subjects(root):
    output = subprocess.check_output(
        ["git", "-C", str(root), "log", "--all", "--format=%s"],
        stderr=subprocess.PIPE,
        text=True,
    )
    return [line.strip() for line in output.splitlines() if line.strip()]


# 两个项目仓共用流水号，从任一仓取号时都须找到另一个独立工作树。
def shared_subjects(root):
    peer_name = PEER_REPOSITORIES.get(root.name)
    if peer_name is None:
        # 工作树改名后无法确认配对仓，继续取号会漏掉另一仓已用的编号。
        raise ValueError(
            f"工作树目录名 {root.name} 不符。请从同级的 CapyTavernClient 或 CapyTavernRes 工作树取号。"
        )

    peer = root.with_name(peer_name)
    if repo_root(peer) != peer.resolve() or peer.resolve() == root:
        raise ValueError(f"{peer} 不是独立的同级 Git 仓库")
    return read_subjects(root) + read_subjects(peer)


# 取同模块的最大流水号加一，未编号的历史标题自动略过。
def next_sequence(subjects, module):
    highest = 0
    for subject in subjects:
        match = TITLE_RE.match(subject)
        if not match:
            continue
        commit_id = match.group(1)
        if commit_id[:3] != module:
            continue
        highest = max(highest, int(commit_id[3:]))
    return highest + 1


# 解析取号参数并输出八位编号。共用历史不完整时阻止取号。
def main():
    parser = argparse.ArgumentParser(description="按模块计算下一个八位提交编号")
    parser.add_argument("--module", required=True, help="三位模块编号，例如 230")
    args = parser.parse_args()

    if args.module not in MODULES:
        print(
            f"[next-id] 未知模块 {args.module}。可用模块：{', '.join(sorted(MODULES))}",
            file=sys.stderr,
        )
        return 1

    try:
        subjects = shared_subjects(repo_root(Path.cwd()))
    except (subprocess.CalledProcessError, OSError, ValueError) as error:
        detail = getattr(error, "stderr", None)
        print(f"[next-id] 无法读取取号所需的 Git 历史：{(detail or str(error)).strip()}", file=sys.stderr)
        return 1

    sequence = next_sequence(subjects, args.module)
    if sequence > 99999:
        print("[next-id] 该模块流水号已用完（99999）。", file=sys.stderr)
        return 1

    print(f"[{args.module}{sequence:05d}]")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
