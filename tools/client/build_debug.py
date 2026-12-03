#!/usr/bin/env python3
"""构建本机试玩用 Mac App 和 Web 包，或启动 Web 预览。"""

import argparse
import ctypes
import fcntl
import hashlib
import json
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit

from macos_template import GODOT_TAG, build_macos_template


class PreviewHandler(SimpleHTTPRequestHandler):
    """从固定的 Web 路径提供试玩资源，每次请求读取当前导出。"""

    def end_headers(self):
        """阻止浏览器为下一次试玩复用旧的引擎脚本或资源包。"""
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def send_head(self):
        """把旧首页引到 Web 入口，仅提供网页导出目录内的文件。"""
        path = urlsplit(self.path).path
        if path in {"/", "/index.html", "/web"}:
            self.send_response(302)
            self.send_header("Location", "/web/")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return None
        if not path.startswith("/web/"):
            self.send_error(404)
            return None
        self.path = self.path[len("/web"):]
        # 旧预览的条件请求也要读取现有文件，避免时间戳相同导致缓存命中。
        del self.headers["If-Modified-Since"]
        return super().send_head()


def run_godot(project, *options):
    """执行一个导入或导出步骤，检查 Godot 打印的错误及退出状态。"""
    result = subprocess.run(
        ["godot", "--headless", "--path", str(project), *options],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        errors="replace",
    )
    if result.returncode or any("ERROR:" in line for line in result.stdout.splitlines()):
        print(result.stdout, file=sys.stderr, end="")
        raise RuntimeError(f"Godot 步骤失败 {options[0]}")


def publish(candidate, destination):
    """用 macOS 的目录交换一次更新两种产物，现有目录在交换前仍可读取。"""
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        raise RuntimeError(f"构建目标必须是目录 {destination}")
    if not destination.exists():
        candidate.rename(destination)
        return

    swap = ctypes.CDLL(None, use_errno=True).renamex_np
    swap.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    swap.restype = ctypes.c_int
    rename_swap = 0x00000002  # macOS <sys/stdio.h> 中的 RENAME_SWAP。
    if swap(os.fsencode(candidate), os.fsencode(destination), rename_swap) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error), str(destination))


def read_game_version(project):
    """从快照的 Godot application 段读取唯一的三段游戏版本。"""
    settings = (project / "project.godot").read_text(encoding="utf-8")
    application = re.search(r"(?ms)^\[application\][^\n]*\n(.*?)(?=^\[|\Z)", settings)
    if application is not None:
        version = re.search(
            r'(?m)^[ \t]*config/version[ \t]*=[ \t]*"([0-9]+\.[0-9]+\.[0-9]+)"[ \t]*(?:;[^\n]*)?$',
            application[1],
        )
        if version is not None:
            return version[1]
    raise RuntimeError("project.godot 的 application/config/version 必须是三段数字版本")


def next_build_number(destination):
    """按上一批双端元数据取号；只有首次导出或旧版无独立构建号才从 1 开始。"""
    if not destination.exists():
        return "1"

    plist_path = destination / "CapyTavernClient.app/Contents/Info.plist"
    # 更名前的本地构建仍可用于续号，双端校验通过后才替换整批产物。
    if not plist_path.is_file():
        plist_path = destination / "CapyTavern.app/Contents/Info.plist"
    web_path = destination / "web/index.html"
    if not plist_path.is_file() or not web_path.is_file():
        raise RuntimeError("上一次试玩产物不完整，请恢复同批 Mac 和 Web 产物后重新构建")
    try:
        with plist_path.open("rb") as source:
            info = plistlib.load(source)
    except plistlib.InvalidFileException as error:
        raise RuntimeError("上一次 Mac 试玩的 Info.plist 无效") from error
    mac_version = info.get("CFBundleShortVersionString", "")
    mac_build = info.get("CFBundleVersion", "")
    html = web_path.read_text(encoding="utf-8")
    web_versions = re.findall(r'<meta name="capytavern-version" content="([^"]*)">', html)
    web_builds = re.findall(r'<meta name="capytavern-build" content="([^"]*)">', html)
    # 旧导出直接用三段版本填 CFBundleVersion，网页当时也没有独立版本元数据。
    if not web_versions and not web_builds and mac_build == mac_version and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", str(mac_version)):
        return "1"
    if web_versions != [mac_version] or web_builds != [mac_build] or not re.fullmatch(r"[1-9][0-9]*", str(mac_build)):
        raise RuntimeError("上一次 Mac 和 Web 版本元数据缺失或不一致，请恢复同批产物后重新构建")
    return str(int(mac_build) + 1)


def build_debug(repo, build, release_commit=None, build_number=None):
    """从同一快照导出两端，统一编号批次的运行时和包版本，验证后一起发布。"""
    build.mkdir(exist_ok=True)
    lock_fd = os.open(build, os.O_RDONLY)
    try:
        # 以构建目录作进程锁，串行发布，同时避免在目录里留下锁文件。
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        destination = build / "debug"
        # CI 传入同一工作流批次号；本地在锁内从上一批完整的成对产物续号。
        build_number = build_number or next_build_number(destination)
        with tempfile.TemporaryDirectory(prefix=".debug-", dir=build) as directory:
            staging = Path(directory)
            project = staging / "client"
            if release_commit:
                # 从提交提取客户端，发布包不会夹带本机未跟踪资源。
                archive = staging / "client.tar"
                subprocess.run(["git", "-C", str(repo), "archive", "-o", str(archive), release_commit, "client"], check=True)
                subprocess.run(["tar", "-xf", str(archive), "-C", str(staging)], check=True)
                archive.unlink()
            else:
                shutil.copytree(repo / "client", project, ignore=shutil.ignore_patterns(".godot", ".DS_Store"))
            game_version = read_game_version(project)
            display_version = f"{game_version}.{build_number}"
            # 两端 PCK 从同一个快照读取构建号，编辑器直接运行继续读三段游戏版本。
            settings_path = project / "project.godot"
            settings = settings_path.read_text(encoding="utf-8")
            settings_path.write_text(settings.replace(
                "[application]\n", f'[application]\nconfig/build_number="{build_number}"\n', 1
            ), encoding="utf-8")
            print(f"构建批次 {display_version}", flush=True)
            candidate = staging / "next"
            web = candidate / "web"
            web.mkdir(parents=True)

            # 后台验收模式从编译后的 Mac 引擎启动，正常打开玩法及 Web 继续采用同一工程。
            version = GODOT_TAG.replace("-stable", ".stable")
            official = Path.home() / "Library/Application Support/Godot/export_templates" / version / "macos.zip"
            if not official.is_file():
                raise RuntimeError(f"缺少 Godot 官方模板 {official}")
            mac_template = build_macos_template(official)
            presets = project / "export_presets.cfg"
            text = presets.read_text(encoding="utf-8")
            text, changed = re.subn(r"(?m)^(\[preset\.0\.options\]\n)",
                                    lambda match: match[1] + f"custom_template/release={json.dumps(str(mac_template), ensure_ascii=False)}\n",
                                    text, count=1)
            if changed != 1:
                raise RuntimeError("找不到 macOS 试玩导出配置")
            presets.write_text(text, encoding="utf-8")

            print("导入 Godot 工程", flush=True)
            run_godot(project, "--import")
            app = candidate / "CapyTavernClient.app"
            print("导出 Mac App 和 Web", flush=True)
            run_godot(project, "--export-release", "macOS", str(app))
            run_godot(project, "--export-release", "Web", str(web / "index.html"))
            shutil.copy2(project / "data/fonts/NotoSansSC-OFL.txt", web)

            # 导出可能成功退出却缺少文件，发布前核对可执行文件和网页启动资源。
            info_path = app / "Contents/Info.plist"
            if not info_path.is_file() or not any(
                path.is_file() and os.access(path, os.X_OK) for path in (app / "Contents/MacOS").glob("*")
            ):
                raise RuntimeError("Mac App 缺少入口文件")
            for name in ("index.html", "index.js", "index.wasm", "index.pck"):
                path = web / name
                if not path.is_file() or path.stat().st_size == 0:
                    raise RuntimeError(f"Web 导出缺少 {name}")

            # 两端必须带各自的 Release 扩展，Web 还依赖可动态链接的引擎侧模块。
            mac_release_name = "libspine_godot.macos.template_release"
            framework = app / "Contents/Frameworks" / f"{mac_release_name}.framework"
            for path in (framework / mac_release_name, framework / "Resources/Info.plist"):
                if not path.is_file() or path.stat().st_size == 0:
                    raise RuntimeError(f"Mac App 缺少 Spine Release Framework 文件 {path.name}")

            web_release_name = "libspine_godot.web.template_release.wasm32.nothreads.wasm"
            for name in ("index.side.wasm", web_release_name):
                path = web / name
                if not path.is_file():
                    raise RuntimeError(f"Web 导出缺少 {name}")
                with path.open("rb") as module:
                    if module.read(8) != b"\x00asm\x01\x00\x00\x00":
                        raise RuntimeError(f"Web 导出的模块无效 {name}")
            index_path = web / "index.html"
            index_html = index_path.read_text(encoding="utf-8")
            if web_release_name not in index_html:
                raise RuntimeError(f"Web 导出未配置 Spine Release 模块 {web_release_name}")

            # 从同一个快照取游戏版本，网页与 App 共用本次自动分配的构建号。修改 plist 必须在封签前完成。
            head, closing_tag, rest = index_html.partition("</head>")
            # 保留导出器生成的产品名，浏览器标签页附上同一批完整版本。
            head, titles = re.subn(r"(<title>[^<]*)(</title>)",
                                   lambda match: f"{match[1]} v{display_version}{match[2]}", head, count=1)
            if titles != 1:
                raise RuntimeError("Web 导出缺少页面标题，无法显示版本")
            if not closing_tag:
                raise RuntimeError("Web 导出缺少 </head>，无法写入版本元数据")
            with info_path.open("rb") as source:
                info = plistlib.load(source)
            info["CFBundleShortVersionString"] = game_version
            info["CFBundleVersion"] = build_number
            with info_path.open("wb") as output:
                plistlib.dump(info, output, sort_keys=False)
            index_path.write_text(
                head
                + f'\t<meta name="capytavern-version" content="{game_version}">\n'
                + f'\t\t<meta name="capytavern-build" content="{build_number}">\n\t'
                + closing_tag + rest,
                encoding="utf-8",
            )

            # Web 静态目录和 Mac 资源目录各自带原样许可，随对应产物交付。
            for name in ("Spine-Runtimes-LICENSE.txt", "godot-cpp-LICENSE.md"):
                notice = project / "bin" / name
                if not notice.is_file() or notice.stat().st_size == 0:
                    raise RuntimeError(f"缺少运行时许可 {name}")
                shutil.copy2(notice, app / "Contents/Resources")
                shutil.copy2(notice, web)
            print("已核对 Mac Framework、Web 模块和两端运行时许可", flush=True)
            # Godot 导出与许可复制均已结束，仅给外层 App 封签，保留内嵌 Framework 的原签名。
            print("本地封签并验证 Mac App", flush=True)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", str(app)], check=True)
            # 递归核对所有架构和内嵌代码，任何签名错误都由临时目录回收，旧产物仍可使用。
            subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True)
            publish(candidate, destination)
            if release_commit:
                publish_release(destination, staging, release_commit, display_version)
    finally:
        os.close(lock_fd)


RELEASE_REPO = "wx383847364/CapyTavernClient"
RELEASE_ASSETS = ("CapyTavernClient-macOS.zip", "CapyTavernClient-Web.zip")
RELEASE_TAG = re.compile(r"playtest-v[0-9]+(?:\.[0-9]+){3}-[0-9a-f]{12}")


def release_source(repo):
    """发布只使用已推到远端 main 的客户端提交和发布脚本。"""
    def git(*args):
        """从项目仓读取提交、状态和远端引用。"""
        return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()

    commit = git("rev-parse", "HEAD")
    if git("status", "--porcelain", "--", "tools/client"):
        raise RuntimeError("发布前请提交构建工具的改动")
    remote = git("ls-remote", "--exit-code", "origin", "refs/heads/main").split()
    if remote != [commit, "refs/heads/main"]:
        raise RuntimeError("发布源码须与远端 main 一致")
    return commit


def publish_release(destination, staging, commit, version):
    """上传到草稿并核对远端摘要，发布成功后才删除旧试玩附件。"""
    def gh(*args):
        """通过 GitHub CLI 调用指定仓库的 Release 接口。"""
        return subprocess.check_output(["gh", *args], text=True).strip()

    def api(path, *args):
        """读取 Release 元数据并限制到当前试玩仓库。"""
        result = gh("api", f"repos/{RELEASE_REPO}/{path}", *args)
        return json.loads(result) if result else None

    # 记录本次上传开始前的正式试玩版，清理范围不包含同时发布的新版。
    previous = [
        item for page in api("releases?per_page=100", "--paginate", "--slurp")
        for item in page if not item["draft"] and RELEASE_TAG.fullmatch(item["tag_name"])
    ]
    if any(item.get("immutable") for item in previous):
        raise RuntimeError("旧试玩 Release 已设为不可变，无法轮换附件")
    mac, web = [staging / name for name in RELEASE_ASSETS]
    subprocess.run(["ditto", "-c", "-k", "--keepParent", str(destination / "CapyTavernClient.app"), str(mac)], check=True)
    shutil.make_archive(str(web.with_suffix("")), "zip", destination, "web")
    expected = {}
    for path in (mac, web):
        with path.open("rb") as source:
            digest = hashlib.sha256()
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
        expected[path.name] = (path.stat().st_size, "sha256:" + digest.hexdigest())

    tag = f"playtest-v{version}-{commit[:12]}"
    gh("release", "create", tag, "--draft", "--target", commit, "--title",
       f"CapyTavernClient 试玩 v{version}", "--notes",
       f"源码提交 {commit}。Web 解压后运行 python3 -m http.server 8765，再访问 /web/。",
       "--repo", RELEASE_REPO)
    gh("release", "upload", tag, str(mac), str(web), "--repo", RELEASE_REPO)
    draft = json.loads(gh("release", "view", tag, "--json", "databaseId", "--repo", RELEASE_REPO))
    release_id = draft["databaseId"]
    uploaded = api(f"releases/{release_id}/assets")
    actual = {item["name"]: (item["size"], item["digest"]) for item in uploaded if item["state"] == "uploaded"}
    if actual != expected:
        raise RuntimeError("远端附件校验失败，旧试玩附件仍可用")
    gh("release", "edit", tag, "--draft=false", "--latest", "--repo", RELEASE_REPO)
    current = api(f"releases/{release_id}")
    if current["draft"] or api("releases/latest")["id"] != release_id:
        raise RuntimeError("无法确认新版为最新发布，保留旧试玩附件")
    print(current["html_url"], flush=True)

    # 仅清理本流程发布的旧附件。保留标签和发布记录，其他 Release 不受影响。
    for old in previous:
        for asset in sum(api(f"releases/{old['id']}/assets?per_page=100", "--paginate", "--slurp"), []):
            if asset["name"] in (*RELEASE_ASSETS, "CapyTavern-macOS.zip", "CapyTavern-Web.zip"):
                api(f"releases/assets/{asset['id']}", "--method", "DELETE")


def main():
    """自动递增构建号，或在本机 8765 端口预览上一次产物。"""
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--release", action="store_true", help="构建并发布 GitHub Release")
    mode.add_argument("--serve", action="store_true", help="启动本地 Web 预览")
    parser.add_argument("--build-number", help="自动构建指定的正整数批次号")
    args = parser.parse_args()
    if args.build_number is not None and (args.release or args.serve or not re.fullmatch(r"[1-9][0-9]*", args.build_number)):
        parser.error("--build-number 只用于普通构建，且必须是正整数")
    repo = Path(__file__).resolve().parents[2]
    build = repo / "build"

    try:
        if args.serve:
            web = build / "debug/web"
            if not (web / "index.html").is_file():
                raise RuntimeError("请先构建试玩包")
            factory = partial(PreviewHandler, directory=str(web))
            with ThreadingHTTPServer(("127.0.0.1", 8765), factory) as server:
                print("http://127.0.0.1:8765/web/", flush=True)
                server.serve_forever()
        else:
            build_debug(repo, build, release_source(repo) if args.release else None, args.build_number)
            print(f"试玩包已更新 {build / 'debug'}")
    except KeyboardInterrupt:
        return 130
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
