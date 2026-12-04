# 战士 Spine 战斗接入方案（P5）

> 此页记录 2026-11-29 的 P5 历史候选。现行客户端使用[四职业整帧 Spine 接入约定](../长期主文档/协作与执行/序列帧%20Spine%20制作提示词.md)。

截至 2026-11-29，友方战士的待机、跑步和普攻已接入主仓工作区。独立功能验收有条件通过，正式落盘和 Mac／Web 本地启动通过独立复验。本阶段覆盖战斗内存活的友方战士。其余职业、敌人和倒地单位继续使用现有占位表现。

## 方案取舍

| 方案 | 优势 | 代价 |
| --- | --- | --- |
| 由行为树或指令驱动 | 能直接对应 AI 决策和玩家操作 | 指令只表示意图。对射程外敌人下达攻击令时应先追击，且 AI 自主出手没有对应的玩家指令。 |
| 由战斗状态轮询驱动 | 循环动作能随状态持续播放 | 显示坐标包含插值和分离推挤，无法单靠坐标识别主动移动。轮询也难以区分两次连续普攻的起手。 |
| 实际移动状态与普攻事件驱动表现状态机（采用） | 手控和 AI 共用触发。跑步跟随实际位移，挥剑跟随实际出手。 | 战斗快照与事件接口各增加一处契约，表现层负责优先级、去重与清理。结算按战斗时钟即时发生，画面挥剑可能晚于伤害反馈。 |

## 动作契约

- [战斗模拟](../../client/scripts/battle/battle_sim.gd) 在定步快照中提供 `motion{seq,moving,facing}`。`seq` 是全场定步序号，`moving` 表示该单位在本步有经场地边界裁剪后仍有效的主动位移。贴墙零位移、分离推挤、闪现和显示插值均不会单独触发跑步。水平主动位移更新朝向，近乎同列时沿用上一朝向。
- [战斗事件](../../client/scripts/battle/battle_events.gd) 提供 `basic_attack_started(source_id, target_id, kind, facing, seq, at, interval)`。友方实际普攻（伤害或治疗）和敌方实际近战出手共用全场递增的攻击序号。事件在冷却生效后、伤害或治疗结算前发出，附出手朝向和有效普攻间隔。信号不写入既有战斗日志，命中、伤害、冷却和随机数仍由战斗模拟决定。
- [战斗视图](../../client/scenes/ui/battle_view.gd) 每个显示帧按单位取最新一条伤害普攻事件，并从最新模拟快照读取移动状态，两者可能来自不同的模拟步。[战士播放器](../../client/scenes/ui/battle_spine_actor.gd) 仅用于存活的友方战士，忽略已消费的序号。主动移动循环 `run`，停步循环 `idle`。显示帧收到新普攻时优先播一次 `attack`。起手保护为 0.18 秒，保护结束后若仍在主动移动则切回 `run`。新攻击序号可重新起手，免去排队。攻击结束时根据当时的移动状态回到循环动作。
- 普攻沿用事件里的出手朝向，目标倒地本身不会打断挥剑。攻击者仍按移动状态切换动作，并在自身倒地、离场或战斗结束时清理播放器。待消费事件按显示帧结算，暂停时可保留最新一条，战斗结束时清空。暂停冻结播放与起手计时。
- 原始动作时长为待机 1.60 秒、跑步 0.60 秒、挥剑 1.72 秒。挥剑速度为 `min(1.6, 1.72 / 有效普攻间隔)`，常规 1.2 秒间隔约为 1.43 倍。极短间隔可能在收势结束前触发下一次攻击。

## 资源与渲染

视图加载一次共享骨架数据，每个战士拥有独立的 `SpineSprite` 和动画轨道。脚点使用战斗显示坐标，按单位占位直径适配大小，水平朝向由骨架镜像。地面在下，单位按脚点顺序绘制，战斗反馈、前景和 HUD 在上，点击仍使用原有命中几何。扩展、骨架、图集、纹理或必需动画不可用时，用原占位显示并继续战斗。

当时的战士资源目录 `client/assets/art/battle/warrior_spine` 已退役，原候选包含 `warrior.spine-json`、`warrior.atlas`、`warrior.png`。Spine 4.2.43 Essential 导出 2048×1024 单页图集，包含 18 个 region。Godot 导入器通过 `.spine-json` 后缀识别 JSON 骨架。可编辑源稿是 `/private/tmp/capytavern-p5-warrior/tank-run.spine`。

隔离构建使用 Godot 4.7.2 stable（`ed1daf0bf`）、Spine 4.2 GDExtension（`5cb78e77d3711ddcd80c7bd043bb11cf70fcc88c`）和 godot-cpp（`c83a65144f01ad65b4fbbca76f1a4108d2fca1f2`）。候选含图集分配与资源注册两处 Godot 4.7 适配，Web 采用单线程 WebAssembly 扩展。标准构建入口为 `python3 tools/client/build_debug.py`，本轮在隔离工程中验证。构建输入、补丁、出包清单和复现步骤见 [构建证据](/private/tmp/capytavern-p5-packaging-61142/verification.txt)。

## 独立验收（seq64891）

| 项目 | 结果 |
| --- | --- |
| 动作与生命周期 | 真实视图和播放器探针 27/27 通过，覆盖三动作、同帧优先级、0.18 秒保护、朝向、脚点、暂停、目标先倒地、重复事件、清理与缺资源回退。 |
| 自动战斗 | 真实 AI、模拟、视图的检查 7/7 通过。两名战士共起手 95 次，全部在射程内，第一次起手前能追击。 |
| 原有结算 | 种子 61142 双战士阵容胜利 71.20 秒、862 条日志，四职业阵容胜利 62.60 秒、769 条日志，和未修改的 HEAD 逐字节一致。 |
| Mac Release | M4 Max／macOS 27.2.1 下，arm64 原生与 Rosetta x86_64 均进入战斗，加载战士资源并完成固定种子对局。实窗能进入酒馆，也能通过参数进入战斗并显示两名战士。 |
| Web Release | Chrome 隔离新档从酒馆招募到实际出征。已核查暂停恢复、倒地清理、其他职业占位、HUD 与本体点击。三个 WASM 同源加载，MIME 为 `application/wasm`，无浏览器报错。最小场景 8 项通过，另验缺骨架回退。 |

未直接验证的场景包括 Mac 指定最低系统（Intel macOS 11、ARM macOS 13）、Mac 实窗鼠标点酒馆出征与焦点内连续三动作，以及前景岩石覆盖单位时的专项点击。游戏内未单帧截到干净的挥剑，出手和动作由探针与 Web 最小场景覆盖。Mac 实窗失焦会自动暂停，测试环境没有辅助功能权限。详细结果、路径和证据见 [独立验收报告](/private/tmp/capytavern-p5-qa-61142/REPORT.md)。

## 构建和分发边界

独立补验（seq66185）接收仓外标准候选的 Mac 整包签名、空缓存导入和 Mac／Web 启动结果。完整三动作的功能验收沿用 seq64891。 [独立补验报告](/private/tmp/capytavern-p5-seal-qa-64891/REPORT.md)

- 标准构建先写入许可通知，再对暂存 App 本地 ad-hoc 封签。验签成功才替换旧产物。新候选的整包及内嵌 Framework 通过 strict 签名验证，arm64 和 x86_64 分别通过核验。程序用失败用例确认旧产物保留。独立补验覆盖成功路径，Gatekeeper 检查拒绝该本地签名。Mac 对外分发仍待 Developer ID 签名和公证验证。 [构建与封签证据](/private/tmp/capytavern-p5-packaging-seal-64891/verification.txt)
- 从三份源资源和空缓存用 Godot 重新生成的 `.import` 描述符，与候选三份逐字节一致。空缓存导入生成纹理、图集和骨架资源，实际加载探针 27/27 通过。正式落盘沿用三份自动生成的描述符，`.godot` 缓存留在仓外。
- Mac arm64 原生和 Rosetta x86_64 均加载战士并进入战斗，固定种子日志与 seq64891 一致。Chrome 用新档招募四人并出征，三个 WASM 同源加载，单线程运行，浏览器零报错。App 的 `Contents/Resources` 和 Web 根均附带与构建输入一致的 Spine Runtime 和 godot-cpp 许可通知。
- App 声明和 Spine 扩展均采用 Intel macOS 11／ARM macOS 13 基线。Godot 模板主程序的 Mach-O 标记较低（Intel 10.13／ARM 11），仍以整包声明为准。对应最低系统实测和 Mac 前台完整操作仍待覆盖。
- 新候选 45 项路径、权限、大小和 SHA-256 均通过独立核对。用户已确认 Spine Runtime 授权覆盖项目集成、Mac 试玩包和 Web 公开试玩（seq67538）。正式集成准备以这份清单为准。向主分支推送 `build/debug/web/` 会触发 Pages 部署，提交与推送沿用项目现有确认规则。 [落盘清单](/private/tmp/capytavern-p5-packaging-seal-64891/landing-manifest.tsv)

## 正式集成复验（seq68408）

主仓落盘的 45 项文件与已验候选的路径、大小、权限、SHA-256 和 Git 属性一致。6 个战斗脚本和 3 份战士源资源也逐字节匹配。测试从主仓复制试玩包到隔离目录，Mac arm64 原生与 Rosetta x86_64 通过整包 strict 验签并加载战士进入战斗，Chrome 从酒馆招募到出征的流程通过。两组固定种子日志均与前次验收一致，完整三动作验收沿用 seq64891。 [正式集成复验报告](/private/tmp/capytavern-p5-integration-qa-67538/REPORT.md)

本轮试玩包覆盖 P5 战士接入。角色与背包（M1-INV）为同期独立任务，合包尚未验收。Intel macOS 11、ARM macOS 13 和 Mac 前台完整鼠标流程仍待实测。Mac 包采用本地 ad-hoc 签名，对外分发仍待 Developer ID 签名和公证。Web 已通过本地试玩，公开部署待推送确认。 [P5 提交候选范围](/private/tmp/capytavern-p5-integration-67538.DDraw5/git-candidate-paths.txt)

[裁决记录](../裁决.md)
