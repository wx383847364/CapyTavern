"""构建带后台验收入口的固定版本 Godot Mac 导出模板。"""

import fcntl
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile


GODOT_TAG = "4.7.2-stable"
GODOT_COMMIT = "ed1daf0bf001b61586d9930840f2f1394092c079"
MOLTENVK_VERSION = "1.4.1"
ACCESSKIT_VERSION = "0.22.3"
ANGLE_VERSION = "7578"
SCONS_VERSION = "4.10.1"
ARCHITECTURES = ("arm64", "x86_64")
RELEASE_MEMBER = "macos_template.app/Contents/MacOS/godot_macos_release.universal"
PATCH = Path(__file__).with_name("godot-macos-background.patch")


def checked(*args, cwd=None):
    """运行原生构建命令，保留失败步骤和工具自己的诊断。"""
    subprocess.run(args, cwd=cwd, check=True)


def download(path, url):
    """只在官方依赖完整下载后写入缓存，失败可从干净文件重试。"""
    if path.is_file():
        return
    pending = path.with_suffix(path.suffix + ".partial")
    checked("curl", "--fail", "--location", "--retry", "2", url, "--output", pending)
    pending.replace(path)


def engine_source(cache):
    """固定到正式导出模板的同一个源码提交，不从浮动分支制作试玩包。"""
    source = cache / "godot"
    if not source.exists():
        with tempfile.TemporaryDirectory(prefix=".source-", dir=cache) as staging:
            checkout = Path(staging) / "godot"
            checked("git", "clone", "--depth", "1", "--branch", GODOT_TAG,
                    "https://github.com/godotengine/godot.git", checkout)
            checkout.rename(source)
    actual = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=source, text=True).strip()
    if actual != GODOT_COMMIT:
        raise RuntimeError(f"Godot 导出模板需要固定提交 {GODOT_COMMIT}，缓存提交为 {actual}")
    if subprocess.run(["git", "apply", "--reverse", "--check", PATCH], cwd=source,
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
        checked("git", "apply", PATCH, cwd=source)
    return source


def native_dependencies(cache):
    """取官方静态依赖，保留 Intel Vulkan 与 macOS 无障碍支持。"""
    molten = cache / "MoltenVK-all.tar.xz"
    accesskit = cache / f"accesskit-c-{ACCESSKIT_VERSION}.zip"
    # 只解出 Godot 链接器所需的静态 Mac 库，发布包无需外挂 Vulkan 运行时。
    sdk = cache / "vulkan-sdk"
    lib = sdk / "lib" / "macos-arm64_x86_64" / "libMoltenVK.a"
    if not lib.is_file():
        download(molten, f"https://github.com/godotengine/moltenvk-osxcross/releases/download/moltenvk-{MOLTENVK_VERSION}/{molten.name}")
        member = subprocess.check_output(["tar", "-tf", molten], text=True)
        match = next((name for name in member.splitlines()
                      if name.endswith("/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a")), None)
        if match is None:
            raise RuntimeError("MoltenVK 官方包缺少通用 macOS 静态库")
        lib.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=lib.parent, delete=False) as output:
            pending = Path(output.name)
            try:
                subprocess.run(["tar", "-xOf", molten, match], stdout=output, check=True)
                pending.replace(lib)
            finally:
                pending.unlink(missing_ok=True)

    access = cache / "accesskit"
    if not ((access / "include/accesskit.h").is_file()
            and all((access / "lib/macos" / arch / "static/libaccesskit.a").is_file() for arch in ARCHITECTURES)):
        download(accesskit, f"https://github.com/godotengine/godot-accesskit-c-static/releases/download/{ACCESSKIT_VERSION}/{accesskit.name}")
        with tempfile.TemporaryDirectory(prefix=".accesskit-", dir=cache) as staging:
            with ZipFile(accesskit) as archive:
                archive.extractall(staging)
            shutil.copytree(Path(staging) / f"accesskit-c-{ACCESSKIT_VERSION}", access, dirs_exist_ok=True)
    angle = cache / "angle"
    angle.mkdir(exist_ok=True)
    for arch in ARCHITECTURES:
        base = f"godot-angle-static-{arch}-macos-release.zip"
        bundle = cache / base
        download(bundle, f"https://github.com/godotengine/godot-angle-static/releases/download/chromium%2F{ANGLE_VERSION}/{base}")
        with ZipFile(bundle) as archive:
            for name in (f"lib{name}.macos.{arch}.a" for name in ("ANGLE", "EGL", "GLES")):
                if not (angle / name).is_file():
                    archive.extract(name, angle)
    return sdk / "lib", access, angle


def build_universal_engine(source, cache):
    """构建两个处理器架构，使用同一份启动策略和静态依赖。"""
    sdk, accesskit, angle = native_dependencies(cache)
    scons = ["scons"] if shutil.which("scons") else ["uv", "tool", "run", "--from", f"scons=={SCONS_VERSION}", "scons"]
    jobs = max(1, min(14, (os.cpu_count() or 4) - 2))
    binaries = []
    for arch in ARCHITECTURES:
        checked(*scons, f"-j{jobs}", "platform=macos", "target=template_release", "production=yes",
                f"arch={arch}", f"vulkan_sdk_path={sdk}", f"accesskit_sdk_path={accesskit}",
                "angle=yes", f"angle_libs={angle}", cwd=source)
        binaries.append(source / "bin" / f"godot.macos.template_release.{arch}")
    universal = cache / "godot-macos-release"
    checked("lipo", "-create", *binaries, "-output", universal)
    found = subprocess.check_output(["lipo", "-archs", universal], text=True).split()
    if set(found) != set(ARCHITECTURES):
        raise RuntimeError(f"Mac 导出模板架构不完整 {found}")
    return universal


def template_cache():
    """按引擎提交、依赖版本和补丁区分可复用的原生构建。"""
    versions = [GODOT_COMMIT, MOLTENVK_VERSION, ACCESSKIT_VERSION, ANGLE_VERSION, SCONS_VERSION]
    fingerprint = hashlib.sha256(PATCH.read_bytes() + "/".join(versions).encode()).hexdigest()[:16]
    return Path.home() / "Library/Caches/CapyTavernClient" / f"godot-{GODOT_TAG}-{fingerprint}"


def build_macos_template(official):
    """复用官方包结构，在缓存中仅替换已编译的 Release 引擎。"""
    cache = template_cache().resolve()
    cache.mkdir(parents=True, exist_ok=True)
    template = cache / "macos.zip"
    with (cache / "build.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if template.is_file():
            return template
        binary = build_universal_engine(engine_source(cache), cache)
        pending = cache / "macos.partial.zip"
        with ZipFile(official) as base, ZipFile(pending, "w") as target:
            for member in base.infolist():
                # 继承官方条目的权限与压缩类型，保持应用入口可执行。
                content = binary.open("rb") if member.filename == RELEASE_MEMBER else base.open(member)
                with content, target.open(member, "w") as output:
                    shutil.copyfileobj(content, output)
        pending.replace(template)
    return template
