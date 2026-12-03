# CapyTavernClient 项目指令

## 序列帧 Spine

角色动作涉及序列帧 Spine 时，开工或重置后先读[序列帧 Spine 制作提示词](doc/长期主文档/协作与执行/序列帧%20Spine%20制作提示词.md)，直接沿用已验证的工具、接入方式和交接流程。

## 需求和修复交付

每次完成需求或 Bug 修复后，都要从本次修改后的同一份工程构建 macOS App、Web 测试端和可从 GitHub Release 下载的试玩版本。

1. 在仓库根目录运行 `python3 tools/client/build_debug.py`，更新 `build/debug/CapyTavernClient.app` 与 `build/debug/web/`。
2. 启动新版 App 和 Web 测试端，确认能进入本次涉及的场景或功能。Web 使用 `python3 tools/client/build_debug.py --serve` 提供本地预览。
3. Git 提交候选包含源码、素材和相关测试。试玩包发布到 GitHub Release，`build/debug/` 仅供本地构建和验证。提交和推送按[现有 Git 规则](doc/长期主文档/协作与执行/Git%20提交与确认规则.md)执行。
4. 源码推送到 `main` 后，从该提交运行 `python3 tools/client/build_debug.py --release`。需要已登录且可写入仓库的 GitHub CLI。脚本上传并校验新版 macOS 和 Web ZIP，发布成功后移除旧试玩附件，保留发布记录和标签。Pages 从最新试玩 Release 部署。
5. 交付时给出 App 路径、Web 地址或入口、验证结果和 Git 状态。任何一端构建或启动失败时，说明实际失败步骤与产物状态。
