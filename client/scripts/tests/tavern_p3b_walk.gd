extends SceneTree
## P3b 整段走查（开窗口，真的用注入鼠标点控件中心）：从空存档起走操作稿 §1.11 的四个示例，
## 加上顺序调整、Esc 层级、保存失败和重试。前后存档 JSON 与截图写到 --out 目录。用法：
##   godot --path client --script res://scripts/tests/tavern_p3b_walk.gd -- --save=/tmp/p3b.json --out=/tmp/p3b
## --save 指向的文件会先被删掉；--perf 单独采集真实显示帧。打印 PASS / FAIL，有失败退出码 1。

var _dir: String = "/tmp/p3b"
var _save: String = "/tmp/p3b.json"
var _scene: Node = null
var _failures: int = 0
var _opened: Array[String] = []
var _measure := false
const SortieSession := preload("res://scripts/tavern/sortie_session.gd")


## 验收只走脚本注入，避免桌面操作或焦点变化打断录制中的路径。
func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg == "--perf":
			_measure = true
		if arg.begins_with("--out="):
			_dir = arg.get_slice("=", 1)
		if arg.begins_with("--save="):
			_save = arg.get_slice("=", 1)
	root.mouse_passthrough = not _measure
	root.unfocusable = not _measure
	DirAccess.make_dir_recursive_absolute(_dir)
	if FileAccess.file_exists(_save):
		DirAccess.remove_absolute(_save)
	_scene = load("res://scenes/tavern/tavern.tscn").instantiate()
	root.add_child(_scene)
	if _measure:
		_performance.call_deferred()
	else:
		_run.call_deferred()


func _check(name: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("PASS  ", name)
	else:
		_failures += 1
		print("FAIL  ", name, "  ", detail)


func _shot(name: String) -> void:
	for i in 5:
		await process_frame
	root.get_texture().get_image().save_png("%s/%s.png" % [_dir, name])


func _dump(name: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(_save) if FileAccess.file_exists(_save) else "{}"
	var file := FileAccess.open("%s/%s.json" % [_dir, name], FileAccess.WRITE)
	file.store_string(text)
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	return parsed if typeof(parsed) == TYPE_DICTIONARY else {}


func _file_text() -> String:
	return FileAccess.get_file_as_string(_save) if FileAccess.file_exists(_save) else ""


## 通过真实视口分发一次指针移动，走查可以在同一次输入返回后立即检查提示。
func _move_pointer(pos: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)


## 将视口内的点击交给原输入分发，覆盖当前窗口缩放。
func _mouse(button: int, pos: Vector2) -> void:
	_move_pointer(pos)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = button
		event.position = pos
		event.global_position = pos
		event.pressed = down
		if down:
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		root.push_input(event, true)
	await process_frame

func _node(node_name: String) -> Control:
	return root.find_child(node_name, true, false) as Control


func _click(node_name: String) -> bool:
	await process_frame
	await process_frame
	var node := _node(node_name)
	if node == null or not node.is_visible_in_tree():
		print("  （找不到可见控件 %s）" % node_name)
		return false
	await _mouse(MOUSE_BUTTON_LEFT, node.get_global_rect().get_center())
	for i in 3:
		await process_frame
	return true


func _has(node_name: String) -> bool:
	var node := _node(node_name)
	return node != null and node.is_visible_in_tree()


## 只读当前实际可见的装备提示，隐藏时返回空字符串。
func _visible_item_tip() -> String:
	if not _has("equipment_tip"):
		return ""
	return "%s\n%s" % [(_node("equipment_tip_title") as Label).text, (_node("equipment_tip_details") as Label).text]


func _disabled(node_name: String) -> bool:
	var node := _node(node_name) as Button
	return node != null and node.disabled


func _esc() -> void:
	var event := InputEventAction.new()
	event.action = "cancel_layer"
	event.pressed = true
	Input.parse_input_event(event)
	await process_frame
	event.pressed = false
	Input.parse_input_event(event)
	await process_frame
	await process_frame


func _wait_idle() -> void:
	var guard := 0
	while _scene.sim.is_moving() and guard < 150:
		await create_timer(0.2).timeout
		guard += 1
	await process_frame


## 以当前布局的点击区验证走近交互，并保留空档招募、整备、保存和重试走查。
func _run() -> void:
	var sim = _scene.sim
	var service = _scene.service
	# 真实面板事件用于核对场景到达与双窗共用门禁。
	sim.events.panel_opened.connect(func(kind: String) -> void: _opened.append(kind))
	await create_timer(0.4).timeout

	print("── 示例一：首次出征（空存档）──")
	_check("空存档：场景里没有队长，队伍 0/4", not sim.has_captain and service.members().is_empty())
	await _shot("A00_empty")
	await _click("hud_bag")
	_check_bag("新档背包为空", [])
	_check_bag_geometry()
	await _shot("Bag00_empty")
	await _click("bag_close")
	_dump("A00_save_before_missing")
	await _click("hud_sortie")
	_check("零成员打开出征面板：确认出征禁用，出现「至少需要一名队员」", sim.panel == "sortie" and _disabled("sortie_confirm") and _has("blocker_no_party"))
	await _shot("A01_sortie_zero")
	await _click("blocker_action_no_party")
	_check("点「去招募」：切到招募面板", sim.panel == "recruit", sim.panel)
	_check("招募卡四个都在，「加入队伍」可点", _has("recruit_warrior") and _has("recruit_mage") and not _disabled("recruit_warrior"))
	await _shot("A02_recruit_panel")
	await _click("recruit_warrior")
	var after := _dump("A03_save_after_first_recruit")
	_check("第一人入队：存档 slots[0]=warrior、队长槽 0、8 件装备", (after["slots"] as Array)[0] == "warrior" and int(after["captainSlot"]) == 0 and (after["equips"]["warrior"] as Dictionary).size() == 8, str(after.get("slots")))
	_check("队长出现在出生点，是战士", sim.has_captain and sim.captain_class == "warrior" and sim.captain_pos == sim.spawn_pos())
	_check("「已加入」且不能重复", _disabled("recruit_warrior") and (_node("recruit_warrior") as Button).text == "已加入")
	await _shot("A04_first_recruited")
	await _click("recruit_rogue")
	_check("第二人入队：队长仍是战士，没有第二个角色", sim.captain_class == "warrior" and service.members().size() == 2)
	await _click("panel_close")
	_check("关闭面板", sim.panel == "")
	await _click("hud_bag")
	_check_bag("招募初始装备只在角色窗", [])
	await _click("bag_close")
	await _click("hud_sortie")
	_check("出征面板：2/4 人，确认可点，没有强制补人要求", not _disabled("sortie_confirm") and not _has("blocker_no_party"))
	await _shot("A05_sortie_ready")
	var before_confirm := _file_text()
	# P4 起确认出征会真的加载战斗；这段只看前置检查，所以注入一次加载失败并拦住场景切换。
	SortieSession.goto_scene = func(_path: String) -> void: pass
	SortieSession.fail_load_left = 1
	await _click("sortie_confirm")
	_check("确认出征：前置检查通过，显示已锁定名单（本段注入加载失败，不进战斗）", _has("locked_title") and _has("load_failed_text"))
	_check("确认出征只做前置检查，存档内容不变（原样写盘）", JSON.stringify(JSON.parse_string(_file_text())) == JSON.stringify(JSON.parse_string(before_confirm)))
	await _shot("A06_sortie_locked")
	await _esc()
	_check("加载失败页按 Esc：关闭面板回酒馆", sim.panel == "")

	print("── 示例二：重复挑战（领奖 → 头像 → 换装 → 天赋 → 出征）──")
	var settled: Dictionary = service.settle("run_p3b_1", "win")
	_check("模拟一场胜利：待领奖", bool(settled["ok"]) and service.state["pendingReward"] != null, str(settled))
	_scene.ui.mark_dirty()
	await _click("hud_sortie")
	_check("有待领奖：确认出征禁用，出现领取战利品入口", _disabled("sortie_confirm") and _has("blocker_pending_reward"))
	await _shot("B00_pending")
	await _click("blocker_action_pending_reward")
	_check("点「领取战利品」：出现按职业的领取列表", _has("reward_warrior") and _has("claim_warrior_shoulder_set"))
	var owned_before: int = (service.state["ownedItems"] as Array).size()
	await _click("claim_warrior_shoulder_set")
	_check("领取后：多一件装备、待领奖清除、确认出征可点", (service.state["ownedItems"] as Array).size() == owned_before + 1 and service.state["pendingReward"] == null and not _disabled("sortie_confirm"))
	await _click("panel_close")
	await _click("party_slot_1")
	_check("点队伍栏战士头像：打开整备面板，场景队长不变", sim.panel == "prepare" and sim.captain_class == "warrior")
	await _click("hud_bag")
	_check_bag("领奖后包中是战士肩甲奖励", ["warrior_shoulder_set"])
	_check_bag_geometry()
	var reward_cell := _node("bag_cell_00") as Button
	# 连续输入之间不等帧和计时器，覆盖指针瞬间划过装备格和空格的情况。
	_move_pointer(reward_cell.get_global_rect().get_center())
	var reward_tip := _visible_item_tip()
	_check("进入背包装备格立刻显示名称、部位、来源和套装效果",
		reward_cell.text.is_empty() and reward_cell.icon != null
		and reward_tip.begins_with("%s\n战士 · 肩膀 · 战利品\n壁垒套装（2 件套）\n" % service.table.item("warrior_shoulder_set")["name"])
		and reward_tip.contains("挑衅守势"))
	await process_frame
	var first_tip_height := _node("equipment_tip").size.y
	_check("首次出现的多行提示高度贴合内容", first_tip_height > 100 and first_tip_height < 175)
	_move_pointer(_node("bag_cell_01").get_global_rect().get_center())
	_check("划入背包空格立即清除旧装备提示", _visible_item_tip().is_empty())
	var helmet_center := _node("equip_slot_helmet").get_global_rect().get_center()
	var chest_center := _node("equip_slot_chest").get_global_rect().get_center()
	_move_pointer(helmet_center)
	var helmet_tip := _visible_item_tip()
	_move_pointer(helmet_center + Vector2(4, 0))
	var continued_tip := _visible_item_tip()
	_move_pointer(chest_center)
	var chest_tip := _visible_item_tip()
	_move_pointer(Vector2(50, 600))
	_check("连续划过角色装备槽时即时切换，格内移动保留，划出立即关闭",
		helmet_tip.begins_with("铁皮盔\n") and continued_tip == helmet_tip
		and chest_tip.begins_with("厚皮胸甲\n") and _visible_item_tip().is_empty())
	_move_pointer(helmet_center)
	await process_frame
	_check("换到少行物品后提示框随内容即时收紧", _node("equipment_tip").size.y < first_tip_height)
	_move_pointer(Vector2(50, 600))
	await _shot("Bag01_claimed")
	_check("背包打开时键盘焦点落在有物格", reward_cell.has_focus())
	await _ui_key("ui_accept")
	_check("键盘从物品格打开比较，默认聚焦取消", _has("preview_text") and _node("equip_cancel").has_focus())
	await _esc()
	await _click("equip_slot_shoulder")
	var candidate := _node("candidate_warrior_shoulder_set") as Button
	if candidate != null:
		_move_pointer(candidate.get_global_rect().get_center())
	_check("角色肩膀只显示部位和图标，候选以图标显示并复用背包提示",
		(_node("equip_label_shoulder") as Label).text == "肩膀"
		and candidate != null and candidate.is_visible_in_tree() and candidate.text.is_empty()
		and candidate.icon != null and _visible_item_tip() == reward_tip)
	var equips_before: String = JSON.stringify(service.state["equips"])
	await _click("candidate_warrior_shoulder_set")
	_check("对比预览不改穿戴", JSON.stringify(service.state["equips"]) == equips_before and _has("preview_text"))
	await _shot("B01_preview")
	_dump("B02_save_before_equip")
	await _ui_key("ui_focus_next")
	_check("Tab 在比较框内切到确认装备", _node("equip_confirm").has_focus())
	await _ui_key("ui_accept")
	_dump("B03_save_after_equip")
	_check("点「装备」后：肩膀换成奖励件，存档一致", service.state["equips"]["warrior"]["shoulder"] == "warrior_shoulder_set" and _file_text().contains("warrior_shoulder_set"))
	_check_bag("换装交付同次刷新：奖励移出、原肩甲回包", ["warrior_shoulder"])
	var equipped_slot := _node("equip_slot_shoulder") as Button
	_move_pointer(equipped_slot.get_global_rect().get_center())
	_check("角色槽的悬停提示同步更新为已穿奖励",
		_visible_item_tip() == reward_tip)
	await _shot("Bag02_equipped")
	var tip := _node("equipment_tip")
	var tip_rect := tip.get_global_rect()
	var slot_rect := equipped_slot.get_global_rect()
	var bag := _node("inventory_window")
	_check("多行提示紧贴装备槽右侧，并覆盖相邻背包窗口",
		tip_rect.size.y > 100 and tip_rect.position.is_equal_approx(Vector2(slot_rect.end.x + 12, slot_rect.position.y))
		and tip_rect.intersects(bag.get_global_rect()) and tip.get_canvas_layer_node().layer > bag.get_canvas_layer_node().layer)
	_move_pointer(reward_cell.get_global_rect().get_center())
	_check("指针经过提示覆盖的背包格时，仍可直接切换到该装备提示",
		tip_rect.has_point(reward_cell.get_global_rect().get_center()) and _visible_item_tip().begins_with("铁皮护肩\n"))
	await _click("bag_close")
	await _click("equip_slot_boots")
	_check("鞋子还没拿到：提示暂无其他可用装备", _has("no_candidates"))
	await _click("talent_t2")
	_check("改天赋：存档 talentId.warrior=t2，当前天赋按钮禁用", service.state["talentId"]["warrior"] == "t2" and _disabled("talent_t2"))
	await _shot("B04_prepare_after")
	await _click("hud_sortie")
	_check("出征面板显示 2 人摘要和天赋", _has("sortie_row_1") and _has("sortie_summary"))
	await _shot("B05_sortie_summary")
	await _click("panel_close")

	print("── 示例三：改变途中目标 ──")
	await _mouse(MOUSE_BUTTON_RIGHT, Vector2(1100, 800))
	await _wait_idle()
	print("  起点 ", sim.captain_pos, " panel=", sim.panel)
	_opened.clear()
	var recruit: Rect2 = sim.object_info("recruit")["rect"]
	await _mouse(MOUSE_BUTTON_LEFT, recruit.get_center())
	await create_timer(0.4).timeout
	_check("正在走向招募公告板", sim.is_moving() and sim.pending_object == "recruit", str(sim.pending_object))
	var prepare: Rect2 = sim.object_info("prepare")["rect"]
	await _mouse(MOUSE_BUTTON_LEFT, prepare.get_center())
	await _wait_idle()
	await create_timer(0.3).timeout
	print("  终点 ", sim.captain_pos, " panel=", sim.panel, " pending=", sim.pending_object)
	_check("改点左侧货台：到达后开整备面板，招募面板没有随后弹出", sim.panel == "prepare" and not _opened.has("recruit") and _opened.count("prepare") == 1, str(_opened))
	await _click("role_close")

	print("── 示例四：切换队长 ──")
	var slots_before: String = JSON.stringify(service.state["slots"])
	var equips_all: String = JSON.stringify(service.state["equips"])
	var pos_before: Vector2 = sim.captain_pos
	var facing_before: float = sim.captain_facing
	await _click("party_slot_2")
	_check("点盗贼头像查看：场景仍是战士", sim.panel == "prepare" and sim.captain_class == "warrior")
	await _shot("D00_view_rogue")
	_dump("D01_save_before_captain")
	await _click("set_captain")
	_dump("D02_save_after_captain")
	_check("设为队长：场景原地改为盗贼，位置朝向不变", sim.captain_class == "rogue" and sim.captain_pos == pos_before and is_equal_approx(sim.captain_facing, facing_before), "%s %s/%s %s/%s" % [sim.captain_class, sim.captain_pos, pos_before, sim.captain_facing, facing_before])
	_check("槽位顺序、全队装备不变，队长槽变为 1", JSON.stringify(service.state["slots"]) == slots_before and JSON.stringify(service.state["equips"]) == equips_all and int(service.state["captainSlot"]) == 1)
	_check("「设为队长」按钮变成「已是队长」且禁用", _disabled("set_captain"))
	await _shot("D03_captain_rogue")

	print("── 顺序调整 ──")
	await _click("move_prev_2")
	_check("盗贼前移：槽位 [rogue, warrior]，队长跟着到槽 0，查看对象仍是盗贼", service.state["slots"][0] == "rogue" and int(service.state["captainSlot"]) == 0 and _has("head_btn_1"))
	_check("最前面的成员「前移」禁用", _disabled("move_prev_1"))
	await _click("move_next_1")
	await _click("move_next_2")
	await _click("move_next_3")
	_check("连续后移到最后：槽位 [warrior, '', '', rogue]（跨过空槽）", service.state["slots"] == ["warrior", "", "", "rogue"], str(service.state["slots"]))
	_check("最后一格「后移」禁用", _disabled("move_next_4"))
	await _shot("E00_moved")

	print("── Esc 层级 ──")
	await _click("hud_sortie")
	await _click("sortie_prepare_1")
	_check("从出征点「整备」：进整备面板且有「返回出征」", sim.panel == "prepare" and _has("prepare_back_sortie"))
	await _esc()
	_check("Esc 返回出征面板", sim.panel == "sortie")
	await _click("sortie_prepare_4")
	await _click("prepare_back_sortie")
	_check("点「返回出征」回到出征面板", sim.panel == "sortie")
	await _esc()
	_check("出征面板 Esc 关闭", sim.panel == "")
	await _click("party_slot_1")
	await _esc()
	_check("队伍栏打开的整备：Esc 直接关回酒馆", sim.panel == "")

	print("── 面板打开时点场景 ──")
	await _click("hud_role")
	var pos_panel: Vector2 = sim.captain_pos
	await _mouse(MOUSE_BUTTON_LEFT, Vector2(1000, 1000 - 150))
	await _mouse(MOUSE_BUTTON_RIGHT, Vector2(200, 700))
	_check("面板打开：点面板外、右键都不会让队长移动，面板还在", sim.panel == "prepare" and not sim.is_moving() and sim.captain_pos == pos_panel)
	await _click("role_close")

	print("── 保存失败与重试 ──")
	service.store.fail_writes = 1
	await _click("hud_role")
	var file_before := _file_text()
	var attempted := await _click("talent_t1")
	_check("保存失败：出现「未保存，本次修改未生效」和重试", attempted and _has("banner_text") and (_node("banner_text") as Label).text == "未保存，本次修改未生效" and _has("banner_retry"))
	_check("失败后内存和文件都还是改前（天赋没变）", service.state["talentId"].get("rogue", "t1") == "t1" and service.state["talentId"].get("warrior", "t2") == "t2" and _file_text() == file_before)
	await _shot("F00_save_failed")
	service.store.fail_writes = 0
	var retried := await _click("banner_retry")
	_check("点重试：保存成功，提示消失", retried and not _has("banner_text") and service.state["talentId"]["warrior"] == "t1")
	service.store.fail_writes = 1
	var before_recruit := _file_text()
	await _click("hud_recruit")
	await _click("recruit_mage")
	_check("招募保存失败：没有留下半个成员，法师还没加入", not service.is_recruited("mage") and _file_text() == before_recruit and _has("banner_retry"))
	service.store.fail_writes = 0
	await _click("banner_retry")
	_check("重试后法师加入，队长不变", service.is_recruited("mage") and sim.captain_class != "mage")
	await _click("panel_close")
	service.store.fail_writes = 1
	await _click("hud_sortie")
	await _click("sortie_confirm")
	_check("确认出征保存失败：留在出征面板，不显示锁定名单", sim.panel == "sortie" and not _has("locked_title") and _has("banner_retry"))
	service.store.fail_writes = 0
	SortieSession.fail_load_left = 1
	await _click("banner_retry")
	_check("重试后进入锁定名单", _has("locked_title"))

	print("── F1/F2 调试键已删除 ──")
	await _click("panel_close")
	var members_now: int = service.members().size()
	var key := InputEventKey.new()
	key.keycode = KEY_F1
	key.physical_keycode = KEY_F1
	key.pressed = true
	Input.parse_input_event(key)
	await process_frame
	await process_frame
	_check("按 F1 不再招募", service.members().size() == members_now)

	await _inventory_walk()

	# 在脚本和窗口销毁前释放测试回调及场景，避免引擎退出阶段回收仍绑定的 GDScript 对象。
	SortieSession.goto_scene = Callable()
	_scene.queue_free()
	await process_frame
	print("RESULT: %s (%d 条失败)" % ["FAIL" if _failures > 0 else "ALL PASS", _failures])
	quit(1 if _failures > 0 else 0)


## 经过视口的 GUI 输入分发验证 Tab 和确认键，不直接调用按钮回调。
func _ui_key(action: StringName) -> void:
	for down: bool in [true, false]:
		var event := InputEventAction.new()
		event.action = action
		event.pressed = down
		root.push_input(event, true)
		await process_frame


## 真实输入按下、移动和释放，让 Godot 自己决定是否进入拖放以及命中的目标槽位。
func _drag(from: String, to: String, cancel: bool = false) -> bool:
	var source := _node(from)
	var target := _node(to)
	if source == null or target == null or not source.is_visible_in_tree() or not target.is_visible_in_tree():
		return false
	var origin := source.get_global_transform_with_canvas() * (source.size * 0.5)
	var destination := target.get_global_transform_with_canvas() * (target.size * 0.5)
	_drag_motion(origin, Vector2.ZERO, false)
	_drag_button(origin, true)
	_drag_motion(origin + Vector2(24, 0), Vector2(24, 0), true)
	_drag_motion(destination, destination - origin - Vector2(24, 0), true)
	await process_frame
	var active := root.gui_is_dragging()
	if cancel:
		await _esc()
		_check("Esc 取消原生拖拽", not root.gui_is_dragging())
	_drag_button(destination, false)
	for frame: int in 3:
		await process_frame
	return active


## 提交与真实鼠标一样的移动位移和按键掩码。
func _drag_motion(at: Vector2, delta: Vector2, held: bool) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	event.relative = delta
	if held:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


## 发送原生左键边沿，比较必须由真正的 GUI 拖放路由打开。
func _drag_button(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	if pressed:
		event.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(event, true)


## 补齐各职业与奖励，保留真实领取和 UI 刷新事务，供 40 件夹具与性能循环共用。
func _collect_remaining() -> void:
	var service = _scene.service
	for class_id: String in service.table.class_ids:
		if not service.is_recruited(class_id):
			service.recruit(class_id)
	for class_id: String in service.table.class_ids:
		for item_id: String in service.table.reward_items(class_id):
			if service.state["ownedItems"].has(item_id):
				continue
			service.settle("inv_" + item_id, "win")
			var claim: Dictionary = service.claim(class_id, item_id)
			_scene.ui.mark_dirty()
			if not _measure:
				await process_frame
				var ids := _visible_bag_ids()
				_check("领奖后背包包含 " + item_id, claim["ok"] and ids.has(item_id) and String(_node("bag_count").get("text")) == "%d 件物品" % ids.size())


## 读取真实格按钮对应的行 ID，且只接受当前可操作的格。
func _visible_bag_ids() -> Array[String]:
	var ids: Array[String] = []
	var loadout := _node("loadout")
	for i in 36:
		if _has("bag_cell_%02d" % i) and not _disabled("bag_cell_%02d" % i):
			ids.append(String(loadout.call("_row_at", i).get("id", "")))
	return ids


## 核对可见内容的精确 ID 集合、件数与单页时隐藏分页控件。
func _check_bag(label: String, expected: Array[String]) -> void:
	var ids := _visible_bag_ids()
	var wanted := expected.duplicate()
	ids.sort()
	wanted.sort()
	_check(label, ids == wanted and _has("bag_count") and String(_node("bag_count").get("text")) == "%d 件物品" % wanted.size()
		and not _has("bag_next") and not _has("bag_previous") and not _has("bag_page"), str(ids))


## 在首开空格和图标已绑定后验证尺寸，避免按钮最小高度撑大后压到相邻格线。
func _check_bag_geometry() -> void:
	var square_grid := true
	for i in 36:
		var cell := _node("bag_cell_%02d" % i) as Button
		square_grid = square_grid and cell.size == Vector2(54, 54)
		if i % 6 > 0:
			var left := _node("bag_cell_%02d" % (i - 1))
			square_grid = square_grid and is_equal_approx(cell.position.x - left.get_rect().end.x, 8.0)
		if i >= 6:
			var above := _node("bag_cell_%02d" % (i - 6))
			square_grid = square_grid and is_equal_approx(cell.position.y - above.get_rect().end.y, 8.0)
	_check("36 格等大的方形格，相邻边框间隔 8 像素", square_grid)


## 核对筛选、格子复用、键鼠比较、失败重试及换回后重新读档。
func _inventory_walk() -> void:
	var service = _scene.service
	await _click("hud_bag")
	_check("单开背包进入 prepare", _scene.sim.panel == "prepare" and _has("inventory_window") and not _has("character_window"))
	await _click("party_slot_1")
	_check("查看成员并开两个窗口", _has("character_window") and _has("inventory_window"))
	var before_browse := _file_text()
	await _click("bag_filter_2")
	_check_bag("消耗品为空", [])
	_check("消耗品空态，空格禁用且不能获得键盘焦点", _has("bag_empty") and _disabled("bag_cell_00") and _node("bag_cell_00").focus_mode == Control.FOCUS_NONE)
	await _click("bag_filter_3")
	_check_bag("材料为空", [])
	_check("材料空态", String(_node("bag_empty").get("text")) == "暂无材料")
	await _click("bag_filter_1")
	_check_bag("装备筛选只显示换下的原肩甲", ["warrior_shoulder"])
	_check("筛选不写盘", _file_text() == before_browse)
	var bag: Control = _node("inventory_window")
	var cells: Array[Node] = bag.find_children("bag_cell_*", "Button", false, false)
	await _collect_remaining()
	var expected: Array[String] = service.table.all_reward_items()
	expected.erase("warrior_shoulder_set")
	expected.append("warrior_shoulder")
	_check("拥有 40 件物品，全队各穿八件", service.state["ownedItems"].size() == 40 and service.state["equips"].size() == 4)
	_check_bag("40 件拥有时背包仅有八件未穿戴装备", expected)
	var before_sort := _file_text()
	await _click("bag_sort")
	_check_bag("整理后保留八个未穿戴 ID", expected)
	_check("整理不写盘", _file_text() == before_sort)
	await _click("bag_filter_0")
	_check_bag("全部分类保留同一组八个 ID", expected)
	_check("筛选和整理都复用 36 格", cells.size() == 36 and cells == bag.find_children("bag_cell_*", "Button", false, false))
	_check_bag_geometry()
	await _shot("Bag03_eight_items")
	var old_cell := "bag_cell_%02d" % _visible_bag_ids().find("warrior_shoulder")
	var before_drag := _file_text()
	var started := await _drag(old_cell, "equip_slot_boots")
	_check("非法拖错槽未比较、未写盘", started and not _has("preview_text") and _file_text() == before_drag)
	started = await _drag(old_cell, "equip_slot_shoulder", true)
	_check("取消拖拽不关闭窗口、不保存", started and _has("character_window") and _has("inventory_window") and not _has("preview_text") and _file_text() == before_drag)
	started = await _drag(old_cell, "equip_slot_shoulder")
	_check("合法拖放仅比较、未写盘", started and _has("preview_text") and _file_text() == before_drag)
	await _esc()
	_check("Esc 先关比较，双窗保持", not _has("preview_text") and _has("character_window") and _has("inventory_window"))
	await _click(old_cell)
	_check("点同一旧件进入相同比较", _has("preview_text") and _file_text() == before_drag)
	await _click("head_btn_2")
	_check("切成员取消比较且队长保持", not _has("preview_text") and _scene.sim.captain_class == "rogue" and _file_text() == before_drag)
	_check_bag("切成员仍只见全队未穿戴的同一组 ID", expected)
	await _click("head_btn_1")
	started = await _drag(old_cell, "equip_slot_shoulder")
	service.store.fail_writes = 1
	await _click("equip_confirm")
	_check("换装写失败保留比较、已穿件和原档", started and _has("preview_text") and _has("banner_retry") and service.state["equips"]["warrior"]["shoulder"] == "warrior_shoulder_set" and _file_text() == before_drag)
	_check_bag("写失败保留八个原背包 ID", expected)
	await _click("banner_retry")
	_check("同一事务重试换回旧件、关闭比较", not _has("preview_text") and not _has("banner_retry") and service.state["equips"]["warrior"]["shoulder"] == "warrior_shoulder")
	expected.erase("warrior_shoulder")
	expected.append("warrior_shoulder_set")
	_check_bag("成功换回后只交换对应的背包 ID", expected)
	await _esc()
	_check("只关闭最后打开的角色窗，仍锁场景", not _has("character_window") and _has("inventory_window") and _scene.sim.panel == "prepare")
	await _esc()
	_check("最后一窗关闭才恢复场景", not _has("inventory_window") and _scene.sim.panel.is_empty())
	service.load_state()
	_scene.ui.mark_dirty()
	await _click("hud_bag")
	_check_bag("从磁盘重载再开背包仍是同一组 ID", expected)
	_check("读档保留战士已穿旧件", service.state["equips"]["warrior"]["shoulder"] == "warrior_shoulder")


## 从实际点击释放到第一帧绘制完成计时，测量代码仅存在于走查脚本。
func _timed_click(tag: String, node_name: String) -> Dictionary:
	var node := _node(node_name)
	if node == null or not node.is_visible_in_tree():
		_check("性能入口找到 " + node_name, false)
		return {"label": tag, "ms": -1.0}
	var at := node.get_global_transform_with_canvas() * (node.size * 0.5)
	_drag_motion(at, Vector2.ZERO, false)
	_drag_button(at, true)
	var started := Time.get_ticks_usec()
	_drag_button(at, false)
	await RenderingServer.frame_post_draw
	return {"label": tag, "ms": (Time.get_ticks_usec() - started) / 1000.0}


## 用真实显示帧间隔测 p95，同时读取当前树、绘制调用和纹理内存。
func _idle_sample(label: String) -> Dictionary:
	for frame: int in 30:
		await RenderingServer.frame_post_draw
	var values := PackedFloat64Array()
	var previous := Time.get_ticks_usec()
	for frame: int in 120:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		values.append((now - previous) / 1000.0)
		previous = now
	values.sort()
	return {
		"label": label, "p95_ms": values[ceili(0.95 * values.size()) - 1],
		"nodes": get_node_count(), "draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"texture_bytes": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED),
	}


## 独立新进程采样首开、双窗静置、20 轮窗口和筛选复用，并写原始数据。
func _performance() -> void:
	await process_frame
	await _collect_remaining()
	var samples: Array[Dictionary] = []
	samples.append(await _idle_sample("tavern_idle"))
	samples.append(await _timed_click("cold_role", "hud_role"))
	samples.append(await _timed_click("cold_bag_second_window", "hud_bag"))
	samples.append(await _idle_sample("dual_idle_before"))
	var bag := _node("inventory_window")
	var original: Array[Node] = bag.find_children("bag_cell_*", "Button", false, false)
	for i: int in 20:
		samples.append(await _timed_click("filter_materials", "bag_filter_3"))
		samples.append(await _timed_click("filter_all", "bag_filter_0"))
		samples.append(await _timed_click("close_bag", "bag_close"))
		samples.append(await _timed_click("close_role", "role_close"))
		samples.append(await _timed_click("warm_role", "hud_role"))
		samples.append(await _timed_click("warm_bag", "hud_bag"))
	samples.append(await _idle_sample("dual_idle_after"))
	_check("20 轮复用原始 36 格", original.size() == 36 and original == bag.find_children("bag_cell_*", "Button", false, false))
	var file := FileAccess.open("%s/performance.json" % _dir, FileAccess.WRITE)
	file.store_string(JSON.stringify({"window": str(root.size), "samples": samples}, "\t"))
	file.close()
	print("PERF ", _dir, "/performance.json")
	quit(1 if _failures > 0 else 0)
