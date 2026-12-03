# 数值表与同步（design/balance）

> 五张表统一从 `/Users/bruce/work/CapyTable/Common/` 编辑，表仓为 `wx383847364/CapyTable`。角色表合并友方与敌方的战斗属性和表现参数。`ClientOnly/` 留给独立的客户端专用表，本批无此类表。导表在本目录成对生成二进制和核对 JSON，客户端继续读取 `client/data/balance/` 中同步的 JSON。
> 字段与流程见 `doc/裁决.md` 的「CapyTable 与调试回填」、「CapyTable 目录与终端导表」和「角色表合并」。下方 P2a 与 N1 段保留历次计算和测试记录，当前表值以 CSV 为准。

## 表清单

| 表仓相对路径 | 行数 | 主键 | 内容、JSON 结构与关联 |
|---|---:|---|---|
| `Common/role.csv` | 7 | `role_id` | 4 个友方职业和 3 种敌人。ID 是 `role.json` 顶层业务键，行内 `role_type` 区分阵营。友方沿用现有编队与存档标识，技能槽指向 `skills.skill_id` |
| `Common/skills.csv` | 20 | `skill_id` | 16 个职业基础技能和 4 个冰法专精技能。按主键还原为 JSON 的 `skills` 对象，保留自动施放、效果顺序和弹道参数 |
| `Common/global.csv` | 9 | `key` | 6 项标量和防护公式、人数缩放、波次。每个键对应 JSON 顶层一项，波次内含 4 条刷怪记录，`enemy` 只引用 `role_type=enemy` 的 `role_id` |
| `Common/modifiers.csv` | 19 | `id` | 15 条天赋修正和 4 条两件套修正，按表内顺序还原为 JSON `rows` 数组。用 `class_id` 引用友方 `role_id`，用 `skill_id` 引用技能 |
| `Common/items.csv` | 40 | `id` | 32 件初始装备和 8 件奖励，按表内顺序还原为 JSON `rows` 数组。`class_id` 引用友方 `role_id`，`slot` 与非空 `set_id` 对应同表元数据，套装的 `pieces` 回指物品 `id` |

导表产物为 `role`、`skills`、`global`、`modifiers` 和 `items` 的同名 `.bin`、`.json`。波次和坐标维护在 `global`，其他关卡布局、项目文案和 Godot 技能资源继续在原位置维护。

## CSV 编辑与还原

- 使用 UTF-8、逗号分隔。前三行依次为策划注释、字段名和类型，第四行起是数据。第一行以 `#` 或 `*` 开头的单元格及第三行填 `not` 的单元格对应整列跳过。CSV 兼容 LF、CRLF 及 UTF-8 BOM。单元格含逗号、双引号或换行时用双引号包住，内部双引号写成两个。主键为必填文本，同表唯一。
- 类型行支持 `str`、`int`、`num`、`bool`、`json` 和 `not`。可选字段留空按各表的缺省规则处理。物品表 `set_id` 填 `\N` 或留空会导出 `null`。JSON 单元格内部使用 JSON 自身的转义和空值语法，文本列保留单元格内容。
- 点路径列按 `.` 重建嵌套对象，父对象由存在的子列建立。主键里的点保留原字符，例如 `mage.frost.frostbolt`。布尔值填小写 `true` 或 `false`。整数用十进制整数，数值用有限的 JSON 数字，保留原精度和小数位。
- 每表末列 `_meta` 是 JSON 对象，整表恰有一个非空单元格，首版放在第一条业务行。生成时将对象各原键还原到 JSON 顶层。角色、技能、全局及修正表保存 `_status`、`_table`，物品表保存 `_status`、`_slots`、`_sets`。
- 角色行不适用的字段留空。当前缺省字段包括非冰法角色的 `frost.*`、各技能按需使用的 `school`、`off_gcd`、`cast_time_s`、`projectile_speed_mps`、`auto_use.*`，以及近战小怪的 `spell.*`。32 件初始物品的 `set_id` 填 `\N`，表明 JSON 中确实存在该键。
- 首次迁移已逐表与 `design/balance/` 和 `client/data/balance/` 的原 JSON 核对结构、值、数值精度、缺省键和数组顺序。合并角色表时，按 `role_type` 将七行反向投影到原职业和敌人字段，再与两处原 JSON 核对，保留原 ID、业务行顺序和所有数值。日常改值从 CSV 发起，单位或字段含义变化按契约确认。

### 列类型与单位

各表主键均为文本，`_meta` 均为 JSON 对象。`{q,w,e,r}` 表示四个独立列。

| 表 | 文本列 | 整数列 | 数值列 | 其余列 |
|---|---|---|---|---|
| 角色共用 | `role_type`、`name`、`color`（无 `#` 的十六进制色码） | `max_hp`（生命点）、`armor`、`magic_resist`（防护点）、`attack.range`（场景单位）、`attack.damage`（伤害或治疗点） | `speed`（场景单位/秒）、`attack.interval`（秒） | — |
| 角色友方专用 | `spine.asset_path`、`spine.skin`、`spine.attack_animation`、`attack.kind`、`resource.kind`、`skills.{q,w,e,r}`、`frost.skills.{q,w,e,r}` | `frost.attack_damage`（伤害点）、`frost.power`（法术强度点）、`resource.max`、`resource.start`、`resource.on_attack`（资源点）、`resource.regen`（资源点/秒） | `tavern_speed`（场景单位/秒）、`spine.run_speed`、`spine.scale`、`threat_coef`（倍率） | — |
| 角色敌方专用 | `attack.school`、`spell.id`、`spell.name`、`spell.school` | `radius`、`spell.range`、`spell.radius`（场景单位）、`spell.damage`（伤害点） | `spell.cast_time`、`spell.cooldown`、`spell.first_at`（秒） | `spell.interruptible` 为布尔值 |
| 技能 | `name`、`target`、`school`、`auto_use.condition`、`auto_use.status` | `cost`（资源点）、`auto_use.priority`、`auto_use.crowd_priority`（排序值）、`auto_use.minimum`（人数） | `cooldown`、`cast_time_s`（秒）、`range`（场景单位）、`projectile_speed_mps`（米/秒）、`auto_use.threshold`（比例，`0.25` 表示 25%） | `off_gcd` 为布尔值，`effects` 为 JSON 数组 |
| 全局 | — | — | — | `value` 为 JSON 值，类型按下文的配置键确定 |
| 修正 | `class_id`、`group`、`skill_id`、`param`、`op` | — | `value` 按 `op` 解读。`add_pct` 是比例，`add_flat` 是持续时间秒数 | — |
| 物品 | `name`、`slot`、`class_id`、`source`、`set_id`（可显式为 null） | — | — | — |

- `effects` 内 `kind`、`center`、`status`、`to` 是文本。`amount` 是效果基值（伤害、治疗或资源点），`radius` 按场景单位，`duration`、`tick` 按秒，`power_coeff`、`interval_mult`、`taken_mult`、`mana_fraction`、`health_fraction` 均为无量纲数。效果可用字段由 `kind` 决定，保留数组顺序和每项原字段。
- 全局 `tick`、`time_limit`、`gcd` 按秒，`crit_chance` 是概率比例，`crit_mult` 是暴击倍率，`heal_threat` 是有效治疗转仇恨系数。`defense_formula` 为含文本 `expr`、`rounding` 和整数 `K`（防护点）的对象。`party_scaling` 为按队伍人数文本键映射 `hp`、`dmg` 倍率的对象。`wave` 为数组，每项包含文本 `enemy`（敌方 `role_id`）和场景单位坐标 `x`、`y`。

## 终端导表

入口和参数说明维护在 CapyTable 根目录 `README.md`。策划可双击表仓 `tools/export_tables.bat`（Windows）或 `tools/export_tables.command`（macOS）直接导出，也可从表仓根目录使用终端预检和应用。

```bash
python3 tools/export_tables.py --check
python3 tools/export_tables.py --project-root /Users/bruce/work/CapyTavernClient --apply
```

默认预检表头、主键、类型及引用，并报告差异。审阅后加 `--apply`，将同一份数据的 Godot Variant 二进制与核对 JSON 写到主仓 `design/balance/`，并同步 JSON 至 `client/data/balance/`。预检通过才更新正式产物。角色调参回填识别新旧表头。

## 角色表（Common/role.csv）

首列 `role_id` 全表唯一，次列 `role_type` 必填，取 `ally`（友方）或 `enemy`（敌方）。友方四职 `warrior`、`rogue`、`mage`、`priest` 沿用编队与存档标识，只有友方参与招募、装备、天赋和调试回填。敌方 `melee`、`caster`、`elite` 沿用波次 ID。导出时 ID 作顶层业务键，`role_type` 保留在对应行内。

原敌方 `attack_range`、`damage`、`interval`、`school` 分别并入 `attack.range`、`attack.damage`、`attack.interval`、`attack.school`。`radius` 和 `spell.*` 保留原含义。施法小怪的普攻距离和伤害显式填 `0`；精英「震地」的预警随 `spell.cast_time`（当前 2.0 秒）。下表是关乎调试的移动和表现字段。

| 字段 | 含义 | 首批默认 |
|---|---|---|
| `speed` | 战斗移动速度，场景单位/秒 | 战士 190、盗贼 230、法师和牧师 180；近战小怪 110、施法小怪 90、精英 85 |
| `tavern_speed` | 大厅移动速度，场景单位/秒 | 四职业均为 220 |
| `spine.asset_path` | 无扩展名的 Godot 资源前缀，加载同前缀的 `.spine-json` 与 `.atlas` | 四职业在大厅与战斗都直接使用本职业整帧资源，前缀为 `res://assets/art/characters/<职业>_sequence/<职业>`，职业键为 `warrior`、`rogue`、`mage`、`priest` |
| `spine.skin` | Spine 皮肤名 | 依次为 `warrior`、`rogue`、`mage`、`priest`，与各自行键一致 |
| `spine.attack_animation` | 普攻时向本职业 Spine 请求的动作名 | 四职业均请求 `attack`。当前战士具备此动作，盗贼、法师、牧师缺少时跳过播放，日志记录职业、动作和资源。伤害与治疗照常结算 |
| `spine.run_speed` | 移动动画播放倍率，大厅用于 `walk`，战斗用于 `run` | 四职业均为 1.00× |
| `spine.scale` | 大厅和战斗共用的角色视觉倍率，各场景保留自己的显示基准。每套资源入场时按源单位固定校准，切动作沿用同一标尺 | 以 1920×1080 场景的站姿脚底至头顶为准，大厅和战斗默认均为 100 像素。战士 3.7878787879×、盗贼 2.4350649351×、法师 2.5568181818×、牧师 2.7394480519× |

现有移速默认值以整数录入。播放速率和显示尺寸分别用各自的基准乘对应倍率，倍率以小数配置，运行时相乘后不额外取整。

调试本地值按职业保存在 `user://role_debug.json`，大厅和战斗移速分开，移动动画速率与显示缩放共用。点击「回填到数据表」才更新当前友方 `role_id` 本场景已调整的移速列及已调整的倍率列。Mac 回填 `/Users/bruce/work/CapyTable/Common/role.csv`，Web 由用户选择并保存角色 CSV。回填后用终端工具预检，审阅并应用后成为正式默认值。

## 计算口径

- 原 v0.2 目标：四人满编、正常操作，约 60～80 秒打赢；四人完全不操作输；一次操作失误不团灭。N1 加强后这些仍是回归参照，是否保持须重新实测，不沿用旧版结论。
- 先按目标定敌人总血量，再倒推各职业单位时间输出与技能数值，不套旧 V2 系数。
- 防护：`减伤比例 = 防护 ÷ (防护 + K)`，K=100，物理吃 `armor`，魔法吃 `magic_resist`。
- 伤害与治疗：加成同类加算，全部算完后只在最后四舍五入取整，最小为 1。
- 消耗：四舍五入取整。时间：保留 0.1 秒；战斗 tick 为 60Hz（1/60 秒）。
- 普攻射程：友方伤害型普攻的 `attack.range` 按双方脚下占地的边缘距离判定，即 `max(0, 脚点中心距 − 双方脚下占地半径) ≤ 射程`。源表已在旧中心距 70/60/420 上各减去标准友方与普通怪各 8 的脚下占地半径，取战士 54、盗贼 44、法师 404，不做额外取整；普通怪等体型下实战攻击边界与旧值一致。牧师普疗、技能与敌方范围仍按中心距判定，数值不变。
- 治疗：`amount` 是治疗量，`effective` 是实际补上的量，仇恨只按 `effective`。
- 独立的修正表记录天赋和两件套对基础技能数值或持续时间的调整，技能槽与目标类型沿用技能表。
- 修正：`add_pct` 同类加算；`add_flat` 按秒增加持续时间。例如战士天赋 `t1` 给「挑衅守势」加 2 秒，穿齐两件套再加 1 秒。天赋或装备变更时从技能基础值重算，避免重复叠加。

## 交付范围与口径说明

- **面板值与有效值**：表里是面板值（防护前）。战斗结算按 `defense_formula` 对每次伤害实时算防护。v0.1 我是把防护折进有效值估算的，两者不等价，所以**所有数字以 P2a 实测为准**，不再声称折算结果等于实测。
- **普攻伤害系**：敌方用 `attack.school`。友方沿用职业默认，战士和盗贼为物理，法师为魔法，牧师为治疗且忽略防护。
- **基线**：数值按「初始 8 件装备已含在职业面板」「默认天赋 t1」「无两件套」调。装备属性表不进 P2，天赋 t2 与两件套只作增量检查。
- **仇恨**：战士 `threat_coef` 取 3.0，保证敌人优先打战士；挑衅只在抢回目标时用。
- **不属于本表**：`arena`、`ally_spawn`、`unit_radius` 这些站位与尺寸字段归程序，同步时保留程序自有文件里的原值。`wave` 的 x、y 沿用 P1 站位。
- **`add_flat`、`party_scaling`**：制作人已认可（`doc/裁决.md`）。

## P2a 重测（实测，bot 操作）

**复跑命令**（测试按同命令复核；要求 `client/data/balance/` 与本目录逐字节一致，否则先同步）：

```
godot --headless --path client --script res://scripts/tests/balance_sweep.gd -- --seeds=40
godot --headless --path client --script res://scripts/tests/balance_sweep.gd -- --seeds=100 --only=1auto
godot --headless --path client --script res://scripts/tests/balance_sweep.gd -- --seeds=40 --only=4auto --talent=t2
godot --headless --path client --script res://scripts/tests/balance_sweep.gd -- --seeds=40 --only=4auto --sets=warrior,rogue,mage,priest
```

种子范围：从 1 起连续 N 个（`--seeds=40` 即 1～40）。导出包可用 `CapyTavernClient --headless -- --battle=N --autoplay --fast --seed=1..40` 对应复核；1 人是 `--battle=1`，2、3 人要加 `--classes=warrior,,,priest`、`--classes=warrior,mage,,priest`。

**v0.2 实测**（`--seeds=40`）：

| 场景 | 胜率 | 胜局中位 | 败局中位 | 目标 |
|---|---|---|---|---|
| 4 人 自动操作 | 100% | 72.4 秒 | - | 60～80 秒打赢 |
| 4 人 不操作 | 0% | - | 44.6 秒 | 必输 |
| 4 人 牧师治疗置 0 | 0% | - | 80.1 秒 | 牧师不可省 |
| 3 人（战、法、牧） | 100% | 76.9 秒 | - | 稳赢 |
| 2 人（战、牧） | 100% | 79.8 秒 | - | 稳赢 |
| 1 人（战） | 55%（100 个种子为 58%） | 78.6 秒 | 77.7 秒 | 胜率 30%～60% |
| 1 人 不操作 | 0% | - | 50.0 秒 | 必输 |

- 4 人天赋全部取 t2：100%、71.5 秒；全两件套：100%、72.3 秒。8 个天赋没有一个让 4 人胜率下降，用时差不到 1 秒。
- 1 人战士取 t2（`战备`）：5%。单人时战士 t1 `坚壁` 明显更强，因为 1 人没有牧师，减伤时间更值钱。这是已知取舍，4 人队里不显现。
- 一次精英「震地」全员都在圈内时约 330 点有效伤害（按 100 物理伤害、四人防护算出），约为全队血量的 20%，不会一下团灭。

**v0.1 → v0.2 的差异与原因**

| 字段 | v0.1 | v0.2 | 原因 |
|---|---|---|---|
| `party_scaling["1"].hp / dmg` | 0.32 / 0.37 | 0.321 / 0.331 | 1 人实测 0%，要进 30%～60% |
| `party_scaling["2"].hp` | 0.38 | 0.34 | 2 人 90.6 秒偏长，压到约 80 秒，留出 120 秒上限的余量 |
| `party_scaling["3"].hp` | 0.75 | 0.65 | 3 人 88.1 秒偏长，压到约 77 秒 |

- v0.1 里「1 人约 40%」是我用折算后的 Python 模型估的，没有在 Godot 上复现，作废。
- **1 人在悬崖边上**：`dmg` 0.331～0.332 是 55%～58%，0.333 就掉到约 27%，0.35 起 0%；`hp` 同理。原因是单人只有战士，扛不扛得住一次震地加施法怪的组合几乎决定胜负，数值对取整很敏感。真人操作会比 bot 灵活，不应以这一项为准；它只保证「1 人能赢也会输」。
- 4 人 72.4 秒比 v0.1 估的 67 秒慢约 8%，在 60～80 秒目标内，接受，不回表。
- 伤害占比、承伤比例这类 v0.1 的估算数，没有在 Godot 上复核，已删除。

**这是机器人操作的结果，不是真人试玩。** 真人结论要等测试和 human 试玩，数值再据此调。盗贼打断在 bot 里每场约 1 次，打断收益要靠真人检验。

## N1 职业属性加强（2026-11-09，估算，未实测）

本次直接修改正式职业源表，目的为提高普通操作的容错和胜利可达性；只改四职业既有血量、普攻伤害及牧师普攻治疗，不改技能、攻速、防护、敌人、人数缩放、字段结构或结算。客户端副本尚未同步，旧包和旧证据仍对应旧值。未启动引擎，不宣称已获胜或验收通过。

### 败局依据与调整幅度

依据 `/tmp/capytavern-f1-qa/evidence/flow.pfyThv/actual_result_battle_log.jsonl`：种子 14608832，四人 44.4 秒全部倒下；战士 17.55 秒、牧师 32.65 秒、法师 36.55 秒、盗贼 44.4 秒倒下。友方累计伤害 882，其中普攻 501、技能 381；敌人初始总血量 4610，均未倒下。牧师普攻治疗有效量 112，技能治疗有效量只有 3。日志只有一次移动和八次技能命令，没有追击普攻或指定治疗命令；实现中无命令时只在射程内普攻/治疗、不追击，因此这不是完整普通操作的胜率样本，不能据其缺口直接倒推出必胜倍率。

先取统一 1.25 倍作为首轮保守加强幅度：增加受压后的反应余量，并提高持续输出及治疗；不为复现少量命令也必胜而把属性放大到数倍。它是待验证候选，不是已证明的最小胜利阈值，不保证相同输入会获胜。技能量与所有其他字段保持原值，以便后续按真实战斗证据归因。

| 职业 | max_hp 旧→新 | 血量倍率 | attack.damage 旧→新 | 普攻/治疗倍率 |
|---|---|---|---|---|
| 战士 | 600→750 | 1.25 | 20→25 | 1.25 |
| 盗贼 | 380→475 | 1.25 | 12→15 | 1.25 |
| 法师 | 300→375 | 1.25 | 15→19 | 1.2667（取整后） |
| 牧师 | 340→425 | 1.25 | 16→20（治疗） | 1.25 |

源表取值公式为 `新值 = floor(旧值 × 1.25 + 0.5)`，正数四舍五入到整数；法师 18.75 取 19，其他结果原本就是整数。只取整一次，不截断。运行时沿用现有规则：伤害在暴击、防护和承伤倍率全部计算后 `max(1, roundi(amount))`；治疗 `roundi(base)` 后截到缺血量，只用有效治疗产生仇恨，满血时增量不生效。普攻增量不传递到技能固定 `amount`，不更改技能消耗或冷却。

### 预期收益与旧目标影响

- **生存**：全队基础血量 1620→2025（+405、+25%）。防护相同、同样承伤节奏且忽略治疗/目标变化时，血量能承受的累计伤害约 +25%；把旧战士 17.55 秒仅按血量比例折算为约 21.94 秒，是固定平均承伤假设下的算术参考，不能预测实际倒地时间。法师多 75 血、牧师多 85 血，给切人、走位和补治疗留余量；不代表可以站着吃预警。
- **持续输出**：不计防护、暴击、走位、技能和急速时，战/贼/法普攻每秒分别为 16.67→20.83、17.14→21.43、10.71→13.57，合计 44.52→55.83（约 +25.40%）。这是三人全程持续攻击的面板口径，实际逐次取整、防护和离开射程会改变结果；牧师不计入伤害。
- **治疗**：牧师普攻 16/1.6=10→20/1.6=12.5 点/秒（+25%），仅在存活、缺血目标在射程且能持续治疗时成立；两项主动治疗技能数值不变。原败局有效技能治疗仅 3，下一轮仍须通过正常选人、追击、治疗和技能操作取证，不能把治疗加值当作操作覆盖。
- **60～80 秒**：用旧版四人自动操作中位 72.4 秒作静态参照，若全程有效总输出倍率介于 1 和 1.2540、其余条件完全固定，等血量用时约 57.7～72.4 秒；借用本场普攻占比 501/882 作敏感性示例约为 63.3 秒。两者都不是新版战斗时间预测：技能循环、走位、倒地及敌人提前死亡都会改变占比。存在低于 60 秒的风险，旧 60～80 秒目标待回归，不据此额外改敌人或攻速。
- **单人/少人**：人数缩放未变，但战士血量及普攻同时 +25%，可能显著提高单人胜率并压缩时间；旧 30%～60% 单人目标及旧 55%/58% 结果不再能代表新版。两人、三人同样需复核，不能只因加强而记稳过。
- **无治疗/完全不操作**：全队血量与输出提高，可能使无治疗队伍甚至完全不操作的局面获胜；旧「牧师不可省」「不操作必输」不能继续保证。无治疗应在独立检查中禁用牧师全部治疗，不能仅移除牧师后混用人数缩放。保留旧结论只作回归对照，不伪称本次仍满足；一次失误不团灭的容错预期也须真实操作验证。

### 交接与验收边界

制作人审范围后另派程序同步客户端副本并复核可加载性；测试按新数值哈希复用现有检查入口，重新记录四人正常操作、完全不操作、无治疗、单人/少人及天赋/两件套的影响。真实胜利必须通过正常战斗产生，回酒馆选职业领奖，核对 `ownedItems`、`pendingReward`、`claimedRuns`，再重启验证保存与同一奖励不能重复领取；不得强写胜利、伪造待领奖或绕过保存。旧 T2 两轮预算及 08:23–08:33 前台时段已经结束，本次源表任务不授权运行、清档或重新使用旧时段。真实保存失败仍单列未验证；F1 隔离工程界面验收、原导出包/T1、P5 和 21/23 进度均不因本次静态修改改变。只 prepare，不提交、不推送。

## 物品表（items.json）

- 字段：`id, name, slot, class_id, source, set_id`；`_slots`、`_sets` 是给界面和校验用的说明，程序可读可不读。
- `slot` 取 `weapon, helmet, chest, shoulder, legs, boots, ring, amulet`，依次是武器、头盔、胸甲、肩膀、裤子、鞋子、戒指、护符。存档 `equips` 的八槽用同一组 id。
- `source`：`initial`（32 件，四职业各八槽）、`reward`（8 件，四职业各一件肩膀、一件鞋子）。招募发放并穿戴的是该职业的 `initial` 八件。
- `reward` 件的 `set_id` 形如 `warrior_set`，同职业的肩膀和鞋子共用一个 `set_id`。初始件的 `set_id` 在 CSV 为 `\N`，同步为 JSON 的 `null`。
- **两件套生效**：同一 `set_id` 的两件都穿上，才启用 `modifiers.json` 里 `group=set` 且 `class_id` 相同的行。set 行按 `class_id` 对应，不另加字段。
- 初始肩膀和鞋子也各有一件，奖励件是替换候选，不会同时再发初始件。物品只能被同 `class_id` 的英雄穿戴。
- id 规则：初始件 `{class_id}_{slot}`，奖励件 `{class_id}_{slot}_set`。
